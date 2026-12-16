--!optimize 2
--!native

--[[
	Mapper 205, a port of MesenCE's MMC3_205: MMC3 multicart with a $6000-$7FFF block register (4 blocks of
	PRG/CHR, the first two 256 KB of PRG).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x6000
	Config.RegisterEnd = 0xFFFF
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local SelectedBlock = 0

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if SelectedBlock >= 2 then
			Page = bit32.band(Page, 0x7F)
			Page = bit32.bor(Page, 0x100)
		end
		if SelectedBlock == 1 or SelectedBlock == 3 then
			Page = bit32.bor(Page, 0x80)
		end
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Page = bit32.band(Page, if SelectedBlock <= 1 then 0x1F else 0x0F)
		Page = bit32.bor(Page, SelectedBlock * 0x10)
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			SelectedBlock = Value % 4
			Core.UpdateState()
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

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
