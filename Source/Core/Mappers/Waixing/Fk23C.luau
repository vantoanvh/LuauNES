--!optimize 2

--[[
	Mapper 176 (FK23C/FK23CA and compatible multicarts), a port of MesenCE's Fk23C: an MMC3 clone with
	outer PRG/CHR bank registers at $5000-$5FFF (mask $5010), NROM/CNROM-like modes, an extended MMC3 mode
	(4 PRG and 8 CHR registers), CHR RAM selection and work RAM banking at $4000-$7FFF.

	Owned State
		A12: MesenCE's A12Watcher (A12 rises count after more than 10 PPU dots low). The IRQ is raised 2
		CPU cycles after the counter reaches 0: MesenCE's delay counts down in the CPU clocks after the PPU
		dot, so the IRQ cycle is the dot's CPU cycle + 2 (the batched PPU may run the dot after that
		cycle's clock).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const A12Watcher = require("@Core/Mappers/A12Watcher")

const ExternalIrq = 1
const A12MinDelay = 10

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		-- Up to 256 KB of CHR RAM and 32 KB of work RAM (iNES 1.0 files without a database entry)
		ChrRamSize = 0x40000,
		ChrRamPageSize = 0x400,
		WorkRamSize = 0x8000,
		WorkRamPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const HasBattery = Cart.Info.HasBattery
	const PrgSize = Cart.PrgSize
	const Mmc3Registers: { number } = table.create(12, 0)
	Mmc3Registers[0] = 0

	local PrgBankingMode = 0
	local OuterChrBankSize = 0
	local SelectChrRam = false
	local Mmc3ChrMode = false
	local CnromChrMode = false
	local PrgBaseBits = 0
	local ChrBaseBits = 0
	local ExtendedMmc3Mode = false
	local WramBankSelect = 0
	local RamInFirstChrBank = false
	local AllowSingleScreenMirroring = false
	local Fk23RegistersEnabled = false
	local WramConfigEnabled = false
	local WramEnabled = false
	local WramWriteProtected = false
	local InvertPrgA14 = false
	local InvertChrA12 = false
	local CurrentRegister = 0
	local IrqReloadValue = 0
	local IrqCounter = 0
	local IrqReload = false
	local IrqEnabled = false
	local MirroringReg = 0
	local CnromChrReg = 0
	-- The CPU cycle whose clock raises the IRQ (-1: none)
	local IrqCycle = -1

	const A12 = A12Watcher(A12MinDelay)

	-- MesenCE's SelectChrPage override: CHR RAM replaces CHR ROM when selected
	const function SelectChrPage(Slot: number, Page: number)
		const UseChrRam = not Cart.HasChrRom() or (SelectChrRam and Cart.ChrRamSize > 0) or (WramConfigEnabled and RamInFirstChrBank and Page <= 7)
		Cart.SelectChrPage(Slot, Page, if UseChrRam then Cartridge.ChrRam else Cartridge.ChrRom)
	end

	const function UpdatePrg()
		if PrgBankingMode <= 2 then
			const Swap = if InvertPrgA14 then 2 else 0
			if ExtendedMmc3Mode then
				const Outer = PrgBaseBits * 2
				Cart.SelectPrgPage(Swap, bit32.bor(Mmc3Registers[6], Outer))
				Cart.SelectPrgPage(1, bit32.bor(Mmc3Registers[7], Outer))
				Cart.SelectPrgPage(2 - Swap, bit32.bor(Mmc3Registers[8], Outer))
				Cart.SelectPrgPage(3, bit32.bor(Mmc3Registers[9], Outer))
			else
				const InnerMask = bit32.rshift(0x3F, PrgBankingMode)
				const Outer = bit32.band(PrgBaseBits * 2, bit32.bnot(InnerMask))
				Cart.SelectPrgPage(Swap, bit32.bor(bit32.band(Mmc3Registers[6], InnerMask), Outer))
				Cart.SelectPrgPage(1, bit32.bor(bit32.band(Mmc3Registers[7], InnerMask), Outer))
				Cart.SelectPrgPage(2 - Swap, bit32.bor(bit32.band(0xFE, InnerMask), Outer))
				Cart.SelectPrgPage(3, bit32.bor(bit32.band(0xFF, InnerMask), Outer))
			end
		elseif PrgBankingMode == 3 then
			Cart.SelectPrgPage2x(0, PrgBaseBits * 2)
			Cart.SelectPrgPage2x(1, PrgBaseBits * 2)
		elseif PrgBankingMode == 4 then
			Cart.SelectPrgPage4x(0, bit32.band(PrgBaseBits, 0xFFE) * 2)
		end
	end

	const function UpdateChr()
		if not Mmc3ChrMode then
			local InnerMask = 0
			if CnromChrMode then
				InnerMask = if OuterChrBankSize ~= 0 then 1 else 3
			end
			for Slot = 0, 7 do
				SelectChrPage(Slot, bit32.bor(bit32.band(CnromChrReg, InnerMask), ChrBaseBits) * 8 + Slot)
			end
		else
			const Swap = if InvertChrA12 then 0x04 else 0
			if ExtendedMmc3Mode then
				const Outer = ChrBaseBits * 8
				SelectChrPage(bit32.bxor(0, Swap), bit32.bor(Mmc3Registers[0], Outer))
				SelectChrPage(bit32.bxor(1, Swap), bit32.bor(Mmc3Registers[10], Outer))
				SelectChrPage(bit32.bxor(2, Swap), bit32.bor(Mmc3Registers[1], Outer))
				SelectChrPage(bit32.bxor(3, Swap), bit32.bor(Mmc3Registers[11], Outer))
				SelectChrPage(bit32.bxor(4, Swap), bit32.bor(Mmc3Registers[2], Outer))
				SelectChrPage(bit32.bxor(5, Swap), bit32.bor(Mmc3Registers[3], Outer))
				SelectChrPage(bit32.bxor(6, Swap), bit32.bor(Mmc3Registers[4], Outer))
				SelectChrPage(bit32.bxor(7, Swap), bit32.bor(Mmc3Registers[5], Outer))
			else
				const InnerMask = if OuterChrBankSize ~= 0 then 0x7F else 0xFF
				const Outer = bit32.band(ChrBaseBits * 8, bit32.bnot(InnerMask))
				SelectChrPage(bit32.bxor(0, Swap), bit32.bor(bit32.band(Mmc3Registers[0], 0xFE, InnerMask), Outer))
				SelectChrPage(bit32.bxor(1, Swap), bit32.bor(bit32.band(bit32.bor(Mmc3Registers[0], 0x01), InnerMask), Outer))
				SelectChrPage(bit32.bxor(2, Swap), bit32.bor(bit32.band(Mmc3Registers[1], 0xFE, InnerMask), Outer))
				SelectChrPage(bit32.bxor(3, Swap), bit32.bor(bit32.band(bit32.bor(Mmc3Registers[1], 0x01), InnerMask), Outer))
				SelectChrPage(bit32.bxor(4, Swap), bit32.bor(bit32.band(Mmc3Registers[2], InnerMask), Outer))
				SelectChrPage(bit32.bxor(5, Swap), bit32.bor(bit32.band(Mmc3Registers[3], InnerMask), Outer))
				SelectChrPage(bit32.bxor(6, Swap), bit32.bor(bit32.band(Mmc3Registers[4], InnerMask), Outer))
				SelectChrPage(bit32.bxor(7, Swap), bit32.bor(bit32.band(Mmc3Registers[5], InnerMask), Outer))
			end
		end
	end

	const function UpdateState()
		const Mirroring = bit32.band(MirroringReg, if AllowSingleScreenMirroring then 0x03 else 0x01)
		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.Vertical)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		end

		UpdatePrg()
		UpdateChr()

		if WramConfigEnabled then
			const RamType = if HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
			Cart.SetCpuMemoryMapping(0x4000, 0x5FFF, (WramBankSelect + 1) % 0x4, RamType, Cartridge.ReadWrite)
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, WramBankSelect, RamType, Cartridge.ReadWrite)
		else
			if WramEnabled then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam, if WramWriteProtected then Cartridge.Read else Cartridge.ReadWrite)
			else
				Cart.RemoveCpuMemoryMapping(0x6000, 0x7FFF)
			end
			Cart.RemoveCpuMemoryMapping(0x4000, 0x5FFF)
		end
	end

	const function Reset(SoftReset: boolean)
		if SoftReset and WramConfigEnabled and SelectChrRam and HasBattery then
			PrgBaseBits = 0
			UpdateState()
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Fk23RegistersEnabled or not WramConfigEnabled then
				if bit32.band(Address, 0x5010) ~= 0x5010 then
					-- Not a register
					return
				end

				const Register = Address % 0x4
				if Register == 0 then
					PrgBankingMode = Value % 0x8
					OuterChrBankSize = bit32.rshift(bit32.band(Value, 0x10), 4)
					SelectChrRam = bit32.btest(Value, 0x20)
					Mmc3ChrMode = not bit32.btest(Value, 0x40)
					PrgBaseBits = bit32.bor(bit32.band(PrgBaseBits, bit32.bnot(0x180)), bit32.band(Value, 0x80) * 2, bit32.band(Value, 0x08) * 16)
				elseif Register == 1 then
					PrgBaseBits = bit32.bor(bit32.band(PrgBaseBits, bit32.bnot(0x7F)), bit32.band(Value, 0x7F))
				elseif Register == 2 then
					PrgBaseBits = bit32.bor(bit32.band(PrgBaseBits, bit32.bnot(0x200)), bit32.band(Value, 0x40) * 8)
					ChrBaseBits = Value
					CnromChrReg = 0
				else
					ExtendedMmc3Mode = bit32.btest(Value, 0x02)
					CnromChrMode = bit32.btest(Value, 0x44)
				end
				UpdateState()
			else
				-- FK23C registers disabled: $5000-$5FFF is the second 4 KB of work RAM bank 2
				Cart.WritePrgRam(Address, Value)
			end
			return
		end

		if CnromChrMode and (Address <= 0x9FFF or Address >= 0xC000) then
			CnromChrReg = Value % 0x4
			UpdateState()
		end

		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			local Data = Value
			if PrgSize == 16384 * 1024 and (Data == 0x46 or Data == 0x47) then
				-- Subtype 2 (16 MB PRG, no CHR ROM): MMC3 registers 6 and 7 are swapped
				Data = bit32.bxor(Data, 1)
			end

			InvertPrgA14 = bit32.btest(Data, 0x40)
			InvertChrA12 = bit32.btest(Data, 0x80)
			CurrentRegister = Data % 0x10
			UpdateState()
		elseif Register == 0x8001 then
			const Index = bit32.band(CurrentRegister, if ExtendedMmc3Mode then 0x0F else 0x07)
			if Index < 12 then
				Mmc3Registers[Index] = Value
				UpdateState()
			end
		elseif Register == 0xA000 then
			MirroringReg = Value % 0x4
			UpdateState()
		elseif Register == 0xA001 then
			local Data = Value
			if not bit32.btest(Data, 0x20) then
				-- Extra bits are ignored when bit 5 is clear
				Data = bit32.band(Data, 0xC0)
			end

			WramBankSelect = Data % 0x4
			RamInFirstChrBank = bit32.btest(Data, 0x04)
			AllowSingleScreenMirroring = bit32.btest(Data, 0x08)
			WramConfigEnabled = bit32.btest(Data, 0x20)
			Fk23RegistersEnabled = bit32.btest(Data, 0x40)

			WramWriteProtected = bit32.btest(Data, 0x40)
			WramEnabled = bit32.btest(Data, 0x80)

			UpdateState()
		elseif Register == 0xC000 then
			IrqReloadValue = Value
		elseif Register == 0xC001 then
			IrqCounter = 0
			IrqReload = true
		elseif Register == 0xE000 then
			IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		else
			IrqEnabled = true
		end
	end

	const function CpuClock()
		if IrqCycle >= 0 and Cart.GetCycleCount() >= IrqCycle then
			IrqCycle = -1
			Cart.SetIrqSource(ExternalIrq)
		end
	end

	const function VramAddressChange(Address: number)
		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) then
			if IrqCounter == 0 or IrqReload then
				IrqCounter = IrqReloadValue
			else
				IrqCounter -= 1
			end

			if IrqCounter == 0 and IrqEnabled then
				IrqCycle = Cart.GetPpuCycleCount() + 2
			end
			IrqReload = false
		end
	end

	-- Counter clocks needed for the IRQ; A12Watcher's rises (over 10 dots low) all pass the MMC3 filter the
	-- PPU's bound counts, and the IRQ comes 2 CPU cycles after the clock
	const function GetDotsUntilIrq(): number
		if not IrqEnabled then
			return math.huge
		end
		const Clocks = if IrqCounter == 0 or IrqReload then IrqReloadValue + 1 else IrqCounter
		return Cart.GetDotsUntilA12Rises(Clocks)
	end

	const function Serialize(Write: (Value: number) -> ())
		A12.Serialize(Write)
		for Index = 0, 11 do
			Write(Mmc3Registers[Index])
		end
		Write(PrgBankingMode)
		Write(OuterChrBankSize)
		Write(if SelectChrRam then 1 else 0)
		Write(if Mmc3ChrMode then 1 else 0)
		Write(if CnromChrMode then 1 else 0)
		Write(PrgBaseBits)
		Write(ChrBaseBits)
		Write(if ExtendedMmc3Mode then 1 else 0)
		Write(WramBankSelect)
		Write(if RamInFirstChrBank then 1 else 0)
		Write(if AllowSingleScreenMirroring then 1 else 0)
		Write(if Fk23RegistersEnabled then 1 else 0)
		Write(if WramConfigEnabled then 1 else 0)
		Write(if WramEnabled then 1 else 0)
		Write(if WramWriteProtected then 1 else 0)
		Write(if InvertPrgA14 then 1 else 0)
		Write(if InvertChrA12 then 1 else 0)
		Write(CurrentRegister)
		Write(IrqReloadValue)
		Write(IrqCounter)
		Write(if IrqReload then 1 else 0)
		Write(if IrqEnabled then 1 else 0)
		Write(MirroringReg)
		Write(CnromChrReg)
		Write(IrqCycle)
	end

	const function Deserialize(Read: () -> number)
		A12.Deserialize(Read)
		for Index = 0, 11 do
			Mmc3Registers[Index] = Read()
		end
		PrgBankingMode = Read()
		OuterChrBankSize = Read()
		SelectChrRam = Read() ~= 0
		Mmc3ChrMode = Read() ~= 0
		CnromChrMode = Read() ~= 0
		PrgBaseBits = Read()
		ChrBaseBits = Read()
		ExtendedMmc3Mode = Read() ~= 0
		WramBankSelect = Read()
		RamInFirstChrBank = Read() ~= 0
		AllowSingleScreenMirroring = Read() ~= 0
		Fk23RegistersEnabled = Read() ~= 0
		WramConfigEnabled = Read() ~= 0
		WramEnabled = Read() ~= 0
		WramWriteProtected = Read() ~= 0
		InvertPrgA14 = Read() ~= 0
		InvertChrA12 = Read() ~= 0
		CurrentRegister = Read()
		IrqReloadValue = Read()
		IrqCounter = Read()
		IrqReload = Read() ~= 0
		IrqEnabled = Read() ~= 0
		MirroringReg = Read()
		CnromChrReg = Read()
		IrqCycle = Read()
	end

	-- InitMapper
	Mmc3ChrMode = true
	-- Subtype 1 (1 MB PRG and CHR ROM) boots in the second 512 KB of PRG
	PrgBaseBits = if PrgSize == 1024 * 1024 and PrgSize == Cart.ChrRomSize then 0x20 else 0

	for Index, Value in { [0] = 0, 2, 4, 5, 6, 7, 0, 1, 0xFE, 0xFF, 0xFF, 0xFF } do
		Mmc3Registers[Index] = Value
	end

	Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterWrite)
	UpdateState()

	const function ShiftCycles(Delta: number)
		if IrqCycle >= 0 then
			IrqCycle += Delta
		end
	end

	return {
		Reset = Reset,
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		ShiftCycles = ShiftCycles,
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
