--!optimize 2
--!native

--[[
	Mapper 47 (NES-QJ, Super Spike V'Ball + Nintendo World Cup), a port of MesenCE's MMC3_47: MMC3 with a
	128 KB outer block register at $6000-$7FFF (written when work RAM is writable).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("./Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x6000
	Config.RegisterEnd = 0xFFFF
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseSelectPrgPage = Core.SelectPrgPage
	const BaseSelectChrPage = Core.SelectChrPage
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local SelectedBlock = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		BaseSelectChrPage(Slot, bit32.band(Page, 0x7F) + SelectedBlock * 0x80, ChrType)
	end

	-- Pages are uint16 in MesenCE: masking a negative page keeps its low bits
	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		BaseSelectPrgPage(Slot, bit32.band(Page, 0x0F) + SelectedBlock * 0x10, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if State.WramEnabled and not State.WramWriteProtected then
				SelectedBlock = Value % 0x2
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(SelectedBlock)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		SelectedBlock = Read()
	end

	const function Reset(_SoftReset: boolean)
		SelectedBlock = 0
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
