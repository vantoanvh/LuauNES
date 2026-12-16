--!optimize 2
--!native

--[[
	Mapper 64 (Tengen RAMBO-1), a port of MesenCE's Rambo1: MMC3-like banking with a third switchable PRG
	bank and 1 KB CHR modes, and an IRQ counter clocked by filtered A12 rises (MesenCE's A12Watcher, 30
	PPU cycles low) or every 4 CPU cycles, firing after a short delay. New builds the mapper; with
	IsMapper158 it is Rambo1_158 (mapper 158: nametables from bit 7 of the CHR registers).

	Design Notes
		The IRQ timing is not predicted: the PPU stays in step with the CPU (no GetDotsUntilIrq). Every
		PPU bus address change is watched (the A12 watcher detects frame wraps on any address).
		MesenCE inverts the CHR slots with "slot ^ (chrMode << 6)"; slot + 64 times the 1 KB page wraps to
		the same uint16 address, so the CHR mode bit has no effect, reproduced by not inverting.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const A12Watcher = require("@Core/Mappers/A12Watcher")

const ExternalIrq = 1
const PpuIrqDelay = 2
const CpuIrqDelay = 1
-- A12Watcher::UpdateVramAddress<30>: PPU cycles A12 must stay low before a rise counts
const A12MinDelay = 30

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function New(Cart: Cartridge.Cart, IsMapper158: boolean): Cartridge.Hooks
	const Registers = buffer.create(16)
	const A12 = A12Watcher(A12MinDelay)

	local IrqEnabled = false
	local IrqCycleMode = false
	local NeedReload = false
	local IrqCounter = 0
	local IrqReloadValue = 0
	local CpuClockCounter = 0
	local PrgMode = 0
	local ChrMode = 0
	local CurrentRegister = 0
	local NeedIrqDelay = 0
	local ForceClock = false
	local Reg8000 = 0
	local RegA000 = 0

	const function ClockIrqCounter(Delay: number)
		if NeedReload then
			-- Hard Drivin' needs the extra count for reload values above 1
			if IrqReloadValue <= 1 then
				IrqCounter = IrqReloadValue + 1
			else
				IrqCounter = (IrqReloadValue + 2) % 0x100
			end
			NeedReload = false
		elseif IrqCounter == 0 then
			IrqCounter = (IrqReloadValue + 1) % 0x100
		end

		IrqCounter = (IrqCounter - 1) % 0x100
		if IrqCounter == 0 and IrqEnabled then
			NeedIrqDelay = Delay
		end
	end

	const function CpuClock()
		if NeedIrqDelay ~= 0 then
			NeedIrqDelay -= 1
			if NeedIrqDelay == 0 then
				Cart.SetIrqSource(ExternalIrq)
			end
		end

		if IrqCycleMode or ForceClock then
			CpuClockCounter = (CpuClockCounter + 1) % 0x4
			if CpuClockCounter == 0 then
				ClockIrqCounter(CpuIrqDelay)
				ForceClock = false
			end
		end
	end

	const function UpdateMirroring()
		Cart.SetMirroringType(if bit32.btest(RegA000, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function UpdatePrgMapping()
		if PrgMode == 0 then
			Cart.SelectPrgPage(0, buffer.readu8(Registers, 6))
			Cart.SelectPrgPage(1, buffer.readu8(Registers, 7))
			Cart.SelectPrgPage(2, buffer.readu8(Registers, 15))
			Cart.SelectPrgPage(3, -1)
		else
			Cart.SelectPrgPage(0, buffer.readu8(Registers, 15))
			Cart.SelectPrgPage(1, buffer.readu8(Registers, 7))
			Cart.SelectPrgPage(2, buffer.readu8(Registers, 6))
			Cart.SelectPrgPage(3, -1)
		end
	end

	const function UpdateChrMapping()
		const Register0 = buffer.readu8(Registers, 0)
		const Register1 = buffer.readu8(Registers, 1)
		Cart.SelectChrPage(0, Register0)
		Cart.SelectChrPage(2, Register1)
		Cart.SelectChrPage(4, buffer.readu8(Registers, 2))
		Cart.SelectChrPage(5, buffer.readu8(Registers, 3))
		Cart.SelectChrPage(6, buffer.readu8(Registers, 4))
		Cart.SelectChrPage(7, buffer.readu8(Registers, 5))

		if bit32.btest(Reg8000, 0x20) then
			Cart.SelectChrPage(1, buffer.readu8(Registers, 8))
			Cart.SelectChrPage(3, buffer.readu8(Registers, 9))
		else
			Cart.SelectChrPage(1, bit32.bor(Register0, 0x01))
			Cart.SelectChrPage(3, bit32.bor(Register1, 0x01))
		end
	end

	const function UpdateState()
		CurrentRegister = Reg8000 % 0x10
		ChrMode = bit32.rshift(Reg8000, 7)
		PrgMode = bit32.rshift(bit32.band(Reg8000, 0x40), 6)
		UpdatePrgMapping()
		UpdateChrMapping()
	end

	-- Mapper 158: CHR register bit 7 selects the nametable of the matching 1 KB (mode 1) or 2 KB slots
	const function WriteNametable(Value: number)
		const Nametable = bit32.rshift(Value, 7)
		const Register = CurrentRegister % 0x8
		if ChrMode == 1 then
			if Register >= 2 and Register <= 5 then
				Cart.SetNametable(Register - 2, Nametable)
			end
		elseif Register == 0 then
			Cart.SetNametable(0, Nametable)
			Cart.SetNametable(1, Nametable)
		elseif Register == 1 then
			Cart.SetNametable(2, Nametable)
			Cart.SetNametable(3, Nametable)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if IsMapper158 then
			if Register == 0x8001 then
				WriteNametable(Value)
			elseif Register == 0xA000 then
				-- Mapper 158 ignores the mirroring register
				return
			end
		end

		if Register == 0x8000 then
			Reg8000 = Value
			UpdateState()
		elseif Register == 0x8001 then
			buffer.writeu8(Registers, CurrentRegister, Value)
			UpdateState()
		elseif Register == 0xA000 then
			RegA000 = Value
			UpdateMirroring()
		elseif Register == 0xC000 then
			IrqReloadValue = Value
		elseif Register == 0xC001 then
			if IrqCycleMode and not bit32.btest(Value, 0x01) then
				-- Leaving CPU cycle mode allows one more clock (Skull & Crossbones)
				ForceClock = true
			end
			IrqCycleMode = bit32.btest(Value, 0x01)
			if IrqCycleMode then
				CpuClockCounter = 0
			end
			NeedReload = true
		elseif Register == 0xE000 then
			IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xE001 then
			IrqEnabled = true
		end
	end

	const function VramAddressChange(Address: number)
		if IrqCycleMode then
			return
		end

		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) then
			ClockIrqCounter(PpuIrqDelay)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 15 do
			Write(buffer.readu8(Registers, Index))
		end
		A12.Serialize(Write)
		Write(Reg8000)
		Write(RegA000)
		Write(CurrentRegister)
		Write(ChrMode)
		Write(PrgMode)
		Write(if IrqEnabled then 1 else 0)
		Write(if IrqCycleMode then 1 else 0)
		Write(if NeedReload then 1 else 0)
		Write(NeedIrqDelay)
		Write(IrqCounter)
		Write(IrqReloadValue)
		Write(CpuClockCounter)
		Write(if ForceClock then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 15 do
			buffer.writeu8(Registers, Index, Read())
		end
		A12.Deserialize(Read)
		Reg8000 = Read()
		RegA000 = Read()
		CurrentRegister = Read()
		ChrMode = Read()
		PrgMode = Read()
		IrqEnabled = Read() ~= 0
		IrqCycleMode = Read() ~= 0
		NeedReload = Read() ~= 0
		NeedIrqDelay = Read()
		IrqCounter = Read()
		IrqReloadValue = Read()
		CpuClockCounter = Read()
		ForceClock = Read() ~= 0
	end

	-- InitMapper
	const PowerOn = Cart.GetPowerOnByte
	Reg8000 = PowerOn()
	RegA000 = PowerOn()
	ChrMode = PowerOn() % 0x2
	PrgMode = PowerOn() % 0x2
	CurrentRegister = PowerOn()

	-- Registers 0-7 as the MMC3's, 8-9 RAMBO-1 only, 15 for the Police Academy prototype's $C000 bank
	buffer.writeu8(Registers, 0, PowerOn(0))
	buffer.writeu8(Registers, 1, PowerOn(2))
	buffer.writeu8(Registers, 2, PowerOn(4))
	buffer.writeu8(Registers, 3, PowerOn(5))
	buffer.writeu8(Registers, 4, PowerOn(6))
	buffer.writeu8(Registers, 5, PowerOn(7))
	buffer.writeu8(Registers, 6, PowerOn(0))
	buffer.writeu8(Registers, 7, PowerOn(1))
	buffer.writeu8(Registers, 8, PowerOn(8))
	buffer.writeu8(Registers, 9, PowerOn(9))
	buffer.writeu8(Registers, 15, PowerOn(2))

	IrqCounter = PowerOn()
	IrqReloadValue = PowerOn()
	NeedReload = bit32.btest(PowerOn(), 0x01)
	IrqEnabled = bit32.btest(PowerOn(), 0x01)

	UpdateState()
	UpdateMirroring()

	return {
		CpuClock = CpuClock,
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return New(Cart, false)
end

return {
	Configure = Configure,
	Create = Create,
	New = New,
}
