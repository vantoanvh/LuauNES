--!optimize 2
--!native

--[[
	Mapper 69 (Sunsoft FME-7 / 5A / 5B), a port of MesenCE's SunsoftFme7: a command register selecting
	eight 1 KB CHR banks, the $6000 bank (PRG ROM or work RAM), three 8 KB PRG banks, mirroring and a
	16-bit CPU cycle IRQ down counter; $C000/$E000 reach the 5B expansion audio.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewSunsoft5bAudio = require("@Core/Mappers/Audio/Sunsoft5bAudio")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		WorkRamSize = 0x8000,
		WorkRamPageSize = 0x2000,
		SaveRamSize = 0x8000,
		SaveRamPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const RamType = if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
	const Audio = NewSunsoft5bAudio(Cart)
	const SetIrqSource = Cart.SetIrqSource

	local Command = 0
	local WorkRamValue = 0
	local IrqEnabled = false
	local IrqCounterEnabled = false
	local IrqCounter = 0
	-- Only kept for save states (MesenCE's register viewer copies)
	const ChrRegs = table.create(8, 0)
	const PrgRegs = table.create(3, 0)

	const function UpdateWorkRam()
		const Page = WorkRamValue % 0x40
		if bit32.btest(WorkRamValue, 0x40) then
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Page, RamType, if WorkRamValue >= 0x80 then Cartridge.ReadWrite else Cartridge.NoAccess)
		else
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Page, Cartridge.PrgRom)
		end
	end

	const function Init()
		Command = Cart.GetPowerOnByte() % 0x10
		Cart.SelectPrgPage(3, -1)
		UpdateWorkRam()
	end

	const function CpuClock()
		if IrqCounterEnabled then
			if IrqCounter == 0 then
				IrqCounter = 0xFFFF
				if IrqEnabled then
					SetIrqSource(ExternalIrq)
				end
			else
				IrqCounter -= 1
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Group = bit32.band(Address, 0xE000)
		if Group == 0x8000 then
			Command = Value % 0x10
		elseif Group == 0xA000 then
			if Command <= 0x7 then
				ChrRegs[Command + 1] = Value
				Cart.SelectChrPage(Command, Value)
			elseif Command == 0x8 then
				WorkRamValue = Value
				UpdateWorkRam()
			elseif Command <= 0xB then
				PrgRegs[Command - 8] = Value % 0x40
				Cart.SelectPrgPage(Command - 9, Value % 0x40)
			elseif Command == 0xC then
				const Mirroring = Value % 4
				if Mirroring == 0 then
					Cart.SetMirroringType(Cartridge.Vertical)
				elseif Mirroring == 1 then
					Cart.SetMirroringType(Cartridge.Horizontal)
				elseif Mirroring == 2 then
					Cart.SetMirroringType(Cartridge.ScreenAOnly)
				else
					Cart.SetMirroringType(Cartridge.ScreenBOnly)
				end
			elseif Command == 0xD then
				IrqEnabled = Value % 2 == 1
				IrqCounterEnabled = Value >= 0x80
				Cart.ClearIrqSource(ExternalIrq)
			elseif Command == 0xE then
				IrqCounter = IrqCounter - IrqCounter % 0x100 + Value
			else
				IrqCounter = IrqCounter % 0x100 + Value * 0x100
			end
		else
			Audio.WriteRegister(Address, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Audio.Serialize(Write)
		Write(Command)
		Write(WorkRamValue)
		Write(if IrqEnabled then 1 else 0)
		Write(if IrqCounterEnabled then 1 else 0)
		Write(IrqCounter)
		for Index = 1, 8 do
			Write(ChrRegs[Index])
		end
		for Index = 1, 3 do
			Write(PrgRegs[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		Audio.Deserialize(Read)
		Command = Read()
		WorkRamValue = Read()
		IrqEnabled = Read() ~= 0
		IrqCounterEnabled = Read() ~= 0
		IrqCounter = Read()
		for Index = 1, 8 do
			ChrRegs[Index] = Read()
		end
		for Index = 1, 3 do
			PrgRegs[Index] = Read()
		end
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		CatchUpAudio = Audio.CatchUp,
		ReportVoices = Audio.ReportVoices,
		ShiftCycles = Audio.ShiftCycles,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
