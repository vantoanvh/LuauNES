--!optimize 2
--!native

--[[
	Mapper 203, a port of MesenCE's Mapper203: value bits 2-7 select a mirrored 16 KB PRG bank, bits 0-1
	the 8 KB CHR bank.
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
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value // 4)
		Cart.SelectPrgPage(1, Value // 4)
		Cart.SelectChrPage(0, Value % 0x4)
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
