--!optimize 2
--!native

--[[
	Mapper 190 (Magic Kid GooGoo), a port of MesenCE's MagicKidGooGoo: a 16 KB PRG bank at $8000 (from
	the low or high 128 KB by register address), PRG bank 0 fixed at $C000 and four 2 KB CHR banks.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x800,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage4x(0, 0)
		Cart.SetMirroringType(Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 and Address <= 0x9FFF then
			Cart.SelectPrgPage(0, Value % 0x8)
		elseif Address >= 0xC000 and Address <= 0xDFFF then
			Cart.SelectPrgPage(0, Value % 0x8 + 0x08)
		elseif bit32.band(Address, 0xA000) == 0xA000 then
			Cart.SelectChrPage(Address % 0x4, Value)
		end
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
