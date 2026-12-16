--!optimize 2

--[[
	Mapper 149 (Sachen SA-0036), a port of MesenCE's Sachen_149: D7 of any $8000-$FFFF write selects the
	8 KB CHR bank.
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
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectChrPage(0, bit32.rshift(Value, 7) % 0x2)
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
