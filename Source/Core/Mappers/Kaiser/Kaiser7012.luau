--!optimize 2

--[[
	Mapper 346 (Kaiser KS7012), a port of MesenCE's Kaiser7012: two fixed write addresses select one of two
	32 KB PRG banks.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 1)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		if Address == 0xE0A0 then
			Cart.SelectPrgPage(0, 0)
		elseif Address == 0xEE36 then
			Cart.SelectPrgPage(0, 1)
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
