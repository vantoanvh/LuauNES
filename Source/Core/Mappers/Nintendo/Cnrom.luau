--!optimize 2
--!native

--[[
	Mapper 3 (CNROM): fixed 32 KB PRG, 8 KB switchable CHR.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = Info.SubMapperId == 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, Cart.GetPowerOnByte())
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectChrPage(0, Value)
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
