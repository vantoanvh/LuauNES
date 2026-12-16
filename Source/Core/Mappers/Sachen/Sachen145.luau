--!optimize 2

--[[
	Mapper 145 (Sachen SA-72007), a port of MesenCE's Sachen_145: writes with A8 and A14 set select the
	8 KB CHR bank from D7.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0x4100) == 0x4100 then
			Cart.SelectChrPage(0, bit32.rshift(Value, 7) % 0x2)
		end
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
