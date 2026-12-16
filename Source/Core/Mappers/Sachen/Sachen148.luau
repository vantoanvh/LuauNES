--!optimize 2

--[[
	Mapper 148 (Sachen SA-0037), a port of MesenCE's Sachen_148: one register with bus conflicts selects
	the 32 KB PRG and 8 KB CHR banks.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 3) % 0x2)
		Cart.SelectChrPage(0, Value % 0x8)
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
