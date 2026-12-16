--!optimize 2
--!native

--[[
	Mappers 54 and 201 (Novel Diamond), a port of MesenCE's NovelDiamond: address bits 0-1 select the 32 KB
	PRG bank, bits 0-2 the 8 KB CHR bank.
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
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		Cart.SelectPrgPage(0, Address % 0x4)
		Cart.SelectChrPage(0, Address % 0x8)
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
