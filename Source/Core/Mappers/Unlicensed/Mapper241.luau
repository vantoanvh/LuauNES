--!optimize 2
--!native

--[[
	Mapper 241, a port of MesenCE's Mapper241: writes to $8000-$FFFF select the 32 KB PRG bank.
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

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value)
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
