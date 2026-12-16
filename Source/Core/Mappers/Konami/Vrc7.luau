--!optimize 2
--!native

--[[
	Mapper 85 (VRC7), a port of MesenCE's VRC7: three switchable 8 KB PRG banks, eight 1 KB CHR banks,
	mirroring, work RAM enable, the VRC IRQ counter and the OPLL expansion audio (muted by control bit 6).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrc7Audio = require("@Core/Mappers/Audio/Vrc7Audio")
const NewVrcIrq = require("./VrcIrq")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const RamType = if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam
	const Irq = NewVrcIrq(Cart)
	const Audio = NewVrc7Audio(Cart)

	local ControlFlags = 0

	-- MesenCE's _controlFlags drive mirroring, work RAM access and the audio mute
	const function UpdateState()
		const Mirroring = ControlFlags % 4
		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.Vertical)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		end

		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, RamType, if ControlFlags >= 0x80 then Cartridge.ReadWrite else Cartridge.NoAccess)
		Audio.SetMuted(bit32.btest(ControlFlags, 0x40))
	end

	const function Init()
		Irq.Reset()
		ControlFlags = 0
		Cart.SelectPrgPage(3, -1)
		-- Disables work RAM and sets the mirroring
		UpdateState()
	end

	const function Reset(_SoftReset: boolean)
		Audio.Reset()
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.btest(Address, 0x10) and bit32.band(Address, 0xF010) ~= 0x9010 then
			Address = bit32.band(bit32.bor(Address, 0x08), 0xFFEF)
		end

		const Register = bit32.band(Address, 0xF038)
		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value % 0x40)
		elseif Register == 0x8008 then
			Cart.SelectPrgPage(1, Value % 0x40)
		elseif Register == 0x9000 then
			Cart.SelectPrgPage(2, Value % 0x40)
		elseif Register == 0x9010 or Register == 0x9030 then
			Audio.WriteRegister(Address, Value)
		elseif Register == 0xA000 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0xA008 then
			Cart.SelectChrPage(1, Value)
		elseif Register == 0xB000 then
			Cart.SelectChrPage(2, Value)
		elseif Register == 0xB008 then
			Cart.SelectChrPage(3, Value)
		elseif Register == 0xC000 then
			Cart.SelectChrPage(4, Value)
		elseif Register == 0xC008 then
			Cart.SelectChrPage(5, Value)
		elseif Register == 0xD000 then
			Cart.SelectChrPage(6, Value)
		elseif Register == 0xD008 then
			Cart.SelectChrPage(7, Value)
		elseif Register == 0xE000 then
			ControlFlags = Value
			UpdateState()
		elseif Register == 0xE008 then
			Irq.SetReloadValue(Value)
		elseif Register == 0xF000 then
			Irq.SetControlValue(Value)
		elseif Register == 0xF008 then
			Irq.AcknowledgeIrq()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(ControlFlags)
		Irq.Serialize(Write)
		Audio.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		ControlFlags = Read()
		Irq.Deserialize(Read)
		Audio.Deserialize(Read)
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		CpuClock = Irq.ProcessCpuClock,
		CatchUpAudio = Audio.CatchUp,
		ShiftCycles = Audio.ShiftCycles,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
