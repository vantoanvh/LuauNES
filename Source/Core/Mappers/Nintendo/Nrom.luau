--!optimize 2
--!native

--[[
	Mapper 0 (NROM): fixed 16/32 KB PRG and 8 KB CHR.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 1)
		Cart.SelectChrPage(0, 0)
	end

	return {
		Init = Init,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
