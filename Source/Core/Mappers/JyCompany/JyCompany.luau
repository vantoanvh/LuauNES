--!optimize 2
--!native

--[[
	Mappers 90, 209 and 211 (J.Y. Company ASIC), a port of MesenCE's JyCompany: PRG modes (8-32 KB banks,
	optional PRG ROM at $6000, bit-reversed bank numbers), CHR modes (1-8 KB banks, block mode, MMC2-like
	latches on mapper 209), nametables from CHR ROM (always on 211, never on 90), a multiplier, and an IRQ
	counter with a prescaler clocked by CPU cycles, PPU A12 rises, PPU rendering reads or CPU writes.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

-- JyIrqSource
const IrqSourceCpuClock = 0
const IrqSourcePpuA12Rise = 1
const IrqSourcePpuRead = 2
const IrqSourceCpuWrite = 3

-- MemoryOperationType of PPU rendering reads
const PpuRenderingRead = 0

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		AllowRegisterRead = true,
	}
end

-- Reverses bits 0-2 and 4-6 (bit 3 is dropped)
const function InvertPrgBits(PrgReg: number, NeedInvert: boolean): number
	if NeedInvert then
		return bit32.band(PrgReg, 0x01) * 64 + bit32.band(PrgReg, 0x02) * 16 + bit32.band(PrgReg, 0x04) * 4 + bit32.rshift(bit32.band(PrgReg, 0x10), 2) + bit32.rshift(bit32.band(PrgReg, 0x20), 4) + bit32.rshift(bit32.band(PrgReg, 0x40), 6)
	end
	return PrgReg
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const MapperId = Cart.Info.MapperId
	const IsMapper209 = MapperId == 209
	const Memory = Cart.Memory
	const ChrRomBase = Cart.ChrRomBase
	const ChrRomSize = Cart.ChrRomSize
	const ChrReadable = Cart.ChrReadable
	const SetIrqSource = Cart.SetIrqSource
	const PrgRegs: { number } = table.create(4, 0)
	PrgRegs[0] = 0
	const ChrLowRegs: { number } = table.create(8, 0)
	ChrLowRegs[0] = 0
	const ChrHighRegs: { number } = table.create(8, 0)
	ChrHighRegs[0] = 0
	const NtLowRegs: { number } = table.create(4, 0)
	NtLowRegs[0] = 0
	const NtHighRegs: { number } = table.create(4, 0)
	NtHighRegs[0] = 0

	local ChrLatch0 = 0
	local ChrLatch1 = 0
	local PrgMode = 0
	local EnablePrgAt6000 = false
	local ChrMode = 0
	local ChrBlockMode = false
	local ChrBlock = 0
	local MirrorChr = false
	local MirroringReg = 0
	local AdvancedNtControl = false
	local DisableNtRam = false
	local NtRamSelectBit = 0
	local IrqEnabled = false
	local IrqSource = IrqSourceCpuClock
	local IrqCountDirection = 0
	local IrqFunkyMode = false
	local IrqFunkyModeReg = 0
	local IrqSmallPrescaler = false
	local IrqPrescaler = 0
	local IrqCounter = 0
	local IrqXorReg = 0
	local MultiplyValue1 = 0
	local MultiplyValue2 = 0
	local RegRamValue = 0
	local LastPpuAddr = 0
	-- Nametables come from the registers: mapper 211 behaves as if N were always set, mapper 90 as if clear
	local NtControl = false

	const function UpdateNtControl()
		NtControl = (AdvancedNtControl or MapperId == 211) and MapperId ~= 90
	end

	const function UpdatePrgState()
		const InvertBits = PrgMode % 0x4 == 0x03
		const PrgReg3 = InvertPrgBits(PrgRegs[3], InvertBits)
		const Mode = PrgMode % 0x4
		const FixedLast = bit32.btest(PrgMode, 0x04)

		if Mode == 0 then
			Cart.SelectPrgPage4x(0, if FixedLast then PrgReg3 else 0x3C)
			if EnablePrgAt6000 then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg3 * 4 + 3, Cartridge.PrgRom)
			end
		elseif Mode == 1 then
			Cart.SelectPrgPage2x(0, InvertPrgBits(PrgRegs[1], InvertBits) * 2)
			Cart.SelectPrgPage2x(1, if FixedLast then PrgReg3 else 0x3E)
			if EnablePrgAt6000 then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg3 * 2 + 1, Cartridge.PrgRom)
			end
		else
			Cart.SelectPrgPage(0, InvertPrgBits(PrgRegs[0], InvertBits))
			Cart.SelectPrgPage(1, InvertPrgBits(PrgRegs[1], InvertBits))
			Cart.SelectPrgPage(2, InvertPrgBits(PrgRegs[2], InvertBits))
			Cart.SelectPrgPage(3, if FixedLast then PrgReg3 else 0x3F)
			if EnablePrgAt6000 then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg3, Cartridge.PrgRom)
			end
		end

		if not EnablePrgAt6000 then
			Cart.RemoveCpuMemoryMapping(0x6000, 0x7FFF)
		end
	end

	const function GetChrReg(RegIndex: number): number
		local Index = RegIndex
		if ChrMode >= 2 and MirrorChr and (Index == 2 or Index == 3) then
			Index -= 2
		end

		if ChrBlockMode then
			-- Mode 0-3: 5-8 low bits from the register, the block above them
			const Shift = ChrMode + 5
			return bit32.band(ChrLowRegs[Index], bit32.lshift(1, Shift) - 1) + bit32.lshift(ChrBlock, Shift)
		end
		return ChrLowRegs[Index] + ChrHighRegs[Index] * 256
	end

	const function UpdateChrState()
		if ChrMode == 0 then
			Cart.SelectChrPage8x(0, GetChrReg(0) * 8)
		elseif ChrMode == 1 then
			Cart.SelectChrPage4x(0, GetChrReg(ChrLatch0) * 4)
			Cart.SelectChrPage4x(1, GetChrReg(ChrLatch1) * 4)
		elseif ChrMode == 2 then
			Cart.SelectChrPage2x(0, GetChrReg(0) * 2)
			Cart.SelectChrPage2x(1, GetChrReg(2) * 2)
			Cart.SelectChrPage2x(2, GetChrReg(4) * 2)
			Cart.SelectChrPage2x(3, GetChrReg(6) * 2)
		else
			for Slot = 0, 7 do
				Cart.SelectChrPage(Slot, GetChrReg(Slot))
			end
		end
	end

	const function UpdateMirroringState()
		if NtControl then
			for Index = 0, 3 do
				Cart.SetNametable(Index, NtLowRegs[Index] % 0x2)
			end
		elseif MirroringReg == 0 then
			Cart.SetMirroringType(Cartridge.Vertical)
		elseif MirroringReg == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif MirroringReg == 2 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		end
	end

	const function UpdateState()
		UpdatePrgState()
		UpdateChrState()
		UpdateMirroringState()
	end

	const function TickIrqCounter()
		const Mask = if IrqSmallPrescaler then 0x07 else 0xFF

		local Prescaler = bit32.band(IrqPrescaler, Mask)
		local ClockIrqCounter = false

		if IrqCountDirection == 0x01 then
			Prescaler = (Prescaler + 1) % 0x100
			ClockIrqCounter = bit32.band(Prescaler, Mask) == 0
		elseif IrqCountDirection == 0x02 then
			-- uint8_t: 0 wraps to $FF (then masked)
			Prescaler = (Prescaler - 1) % 0x100
			ClockIrqCounter = Prescaler == 0
		end
		IrqPrescaler = bit32.band(IrqPrescaler, 0xFF - Mask) + bit32.band(Prescaler, Mask)

		if ClockIrqCounter then
			if IrqCountDirection == 0x01 then
				IrqCounter = (IrqCounter + 1) % 0x100
				if IrqCounter == 0 and IrqEnabled then
					SetIrqSource(ExternalIrq)
				end
			else
				IrqCounter = (IrqCounter - 1) % 0x100
				if IrqCounter == 0xFF and IrqEnabled then
					SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	const function ReadRegister(Address: number): number
		const Register = bit32.band(Address, 0xF803)
		if Register == 0x5000 then
			-- DIP switches
			return 0
		elseif Register == 0x5800 then
			return MultiplyValue1 * MultiplyValue2 % 0x100
		elseif Register == 0x5801 then
			return bit32.rshift(MultiplyValue1 * MultiplyValue2, 8) % 0x100
		elseif Register == 0x5803 then
			return RegRamValue
		end

		return Cart.GetOpenBus()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			const Register = bit32.band(Address, 0xF803)
			if Register == 0x5800 then
				MultiplyValue1 = Value
			elseif Register == 0x5801 then
				MultiplyValue2 = Value
			elseif Register == 0x5803 then
				RegRamValue = Value
			end
		else
			const Register = bit32.band(Address, 0xF007)
			const Group = bit32.band(Register, 0xF000)
			if Group == 0x8000 then
				PrgRegs[Address % 0x4] = bit32.band(Value, 0x7F)
			elseif Group == 0x9000 then
				ChrLowRegs[Address % 0x8] = Value
			elseif Group == 0xA000 then
				ChrHighRegs[Address % 0x8] = Value
			elseif Group == 0xB000 then
				if Register <= 0xB003 then
					NtLowRegs[Address % 0x4] = Value
				else
					NtHighRegs[Address % 0x4] = Value
				end
			elseif Register == 0xC000 then
				if bit32.btest(Value, 0x01) then
					IrqEnabled = true
				else
					IrqEnabled = false
					Cart.ClearIrqSource(ExternalIrq)
				end
			elseif Register == 0xC001 then
				IrqCountDirection = bit32.rshift(Value, 6) % 0x4
				IrqFunkyMode = bit32.btest(Value, 0x08)
				IrqSmallPrescaler = bit32.btest(Value, 0x04)
				IrqSource = Value % 0x4
			elseif Register == 0xC002 then
				IrqEnabled = false
				Cart.ClearIrqSource(ExternalIrq)
			elseif Register == 0xC003 then
				IrqEnabled = true
			elseif Register == 0xC004 then
				IrqPrescaler = bit32.bxor(Value, IrqXorReg)
			elseif Register == 0xC005 then
				IrqCounter = bit32.bxor(Value, IrqXorReg)
			elseif Register == 0xC006 then
				IrqXorReg = Value
			elseif Register == 0xC007 then
				IrqFunkyModeReg = Value
			elseif Register == 0xD000 then
				PrgMode = Value % 0x8
				ChrMode = bit32.rshift(Value, 3) % 0x4
				AdvancedNtControl = bit32.btest(Value, 0x20)
				DisableNtRam = bit32.btest(Value, 0x40)
				EnablePrgAt6000 = bit32.btest(Value, 0x80)
				UpdateNtControl()
			elseif Register == 0xD001 then
				MirroringReg = Value % 0x4
			elseif Register == 0xD002 then
				NtRamSelectBit = bit32.band(Value, 0x80)
			elseif Register == 0xD003 then
				MirrorChr = bit32.btest(Value, 0x80)
				ChrBlockMode = not bit32.btest(Value, 0x20)
				ChrBlock = bit32.rshift(bit32.band(Value, 0x18), 2) + Value % 0x2
			end
		end

		UpdateState()
	end

	const function CpuClock()
		if IrqSource == IrqSourceCpuClock or (IrqSource == IrqSourceCpuWrite and Cart.IsCpuWrite()) then
			TickIrqCounter()
		end
	end

	const function ReadVram(Address: number, OperationType: number): number
		if IrqSource == IrqSourcePpuRead and OperationType == PpuRenderingRead then
			TickIrqCounter()
		end

		-- Nametables from CHR ROM affect reads only
		if Address >= 0x2000 and NtControl then
			const NtIndex = (bit32.band(Address, 0x2FFF) - 0x2000) // 0x400
			const NtLow = NtLowRegs[NtIndex]
			if DisableNtRam or bit32.band(NtLow, 0x80) ~= NtRamSelectBit then
				const ChrOffset = (NtLow + NtHighRegs[NtIndex] * 256) * 0x400 + Address % 0x400
				if ChrRomSize > ChrOffset then
					return buffer.readu8(Memory, ChrRomBase + ChrOffset)
				end
				return 0
			end
		end

		-- InternalReadVram
		const Base = ChrReadable[Address // 256]
		if Base >= 0 then
			return buffer.readu8(Memory, Base + Address % 256)
		end
		return Address % 256
	end

	const function VramAddressChange(Address: number)
		if IrqSource == IrqSourcePpuA12Rise and bit32.btest(Address, 0x1000) and not bit32.btest(LastPpuAddr, 0x1000) then
			TickIrqCounter()
		end
		LastPpuAddr = Address

		if IsMapper209 then
			const Masked = bit32.band(Address, 0x2FF8)
			if Masked == 0x0FD8 or Masked == 0x0FE8 then
				const Latch = bit32.band(bit32.rshift(Address, 4), bit32.band(bit32.rshift(Address, 10), 0x04) + 0x02)
				if Address < 0x1000 then
					ChrLatch0 = Latch
				else
					ChrLatch1 = Latch
				end
				UpdateChrState()
			end
		end
	end

	-- PPU-clocked IRQ sources: ticks until the counter reaches its IRQ value; at most one A12 rise per dot,
	-- at most two rendering reads per dot (sprite pattern fetches)
	const function GetDotsUntilIrq(): number
		if not IrqEnabled or (IrqSource ~= IrqSourcePpuA12Rise and IrqSource ~= IrqSourcePpuRead) or (IrqCountDirection ~= 0x01 and IrqCountDirection ~= 0x02) then
			return math.huge
		end

		const Period = if IrqSmallPrescaler then 0x08 else 0x100
		const Prescaler = IrqPrescaler % Period

		local FirstClockTicks: number
		local CounterClocks: number

		if IrqCountDirection == 0x01 then
			FirstClockTicks = Period - Prescaler
			CounterClocks = 256 - IrqCounter
		else
			FirstClockTicks = if Prescaler >= 1 then Prescaler else Period
			CounterClocks = IrqCounter + 1
		end

		const Ticks = FirstClockTicks + (CounterClocks - 1) * Period
		if IrqSource == IrqSourcePpuRead then
			return (Ticks + 1) // 2
		end
		return Ticks
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 3 do
			Write(PrgRegs[Index])
		end
		for Index = 0, 7 do
			Write(ChrLowRegs[Index])
		end
		for Index = 0, 7 do
			Write(ChrHighRegs[Index])
		end
		for Index = 0, 3 do
			Write(NtLowRegs[Index])
		end
		for Index = 0, 3 do
			Write(NtHighRegs[Index])
		end
		Write(ChrLatch0)
		Write(ChrLatch1)
		Write(PrgMode)
		Write(if EnablePrgAt6000 then 1 else 0)
		Write(ChrMode)
		Write(if ChrBlockMode then 1 else 0)
		Write(ChrBlock)
		Write(if MirrorChr then 1 else 0)
		Write(MirroringReg)
		Write(if AdvancedNtControl then 1 else 0)
		Write(if DisableNtRam then 1 else 0)
		Write(NtRamSelectBit)
		Write(if IrqEnabled then 1 else 0)
		Write(IrqSource)
		Write(LastPpuAddr)
		Write(IrqCountDirection)
		Write(if IrqFunkyMode then 1 else 0)
		Write(IrqFunkyModeReg)
		Write(if IrqSmallPrescaler then 1 else 0)
		Write(IrqPrescaler)
		Write(IrqCounter)
		Write(IrqXorReg)
		Write(MultiplyValue1)
		Write(MultiplyValue2)
		Write(RegRamValue)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 3 do
			PrgRegs[Index] = Read()
		end
		for Index = 0, 7 do
			ChrLowRegs[Index] = Read()
		end
		for Index = 0, 7 do
			ChrHighRegs[Index] = Read()
		end
		for Index = 0, 3 do
			NtLowRegs[Index] = Read()
		end
		for Index = 0, 3 do
			NtHighRegs[Index] = Read()
		end
		ChrLatch0 = Read()
		ChrLatch1 = Read()
		PrgMode = Read()
		EnablePrgAt6000 = Read() ~= 0
		ChrMode = Read()
		ChrBlockMode = Read() ~= 0
		ChrBlock = Read()
		MirrorChr = Read() ~= 0
		MirroringReg = Read()
		AdvancedNtControl = Read() ~= 0
		DisableNtRam = Read() ~= 0
		NtRamSelectBit = Read()
		IrqEnabled = Read() ~= 0
		IrqSource = Read()
		LastPpuAddr = Read()
		IrqCountDirection = Read()
		IrqFunkyMode = Read() ~= 0
		IrqFunkyModeReg = Read()
		IrqSmallPrescaler = Read() ~= 0
		IrqPrescaler = Read()
		IrqCounter = Read()
		IrqXorReg = Read()
		MultiplyValue1 = Read()
		MultiplyValue2 = Read()
		RegRamValue = Read()
		UpdateNtControl()
	end

	-- InitMapper
	Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterAny)
	ChrLatch0 = 0
	ChrLatch1 = 4
	UpdateNtControl()
	UpdateState()

	return {
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		ReadVram = ReadVram,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
