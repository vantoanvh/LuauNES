--!optimize 2

--[[
	Mapper 184 (Sunsoft-1), a port of MesenCE's Sunsoft184: fixed 32 KB PRG and two 4 KB CHR banks set by
	writes to $6000-$7FFF; the upper bank's top bit is always set.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		RegisterStart = 0x6000,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectChrPage(0, Value % 0x8)
		Cart.SelectChrPage(1, 0x04 + bit32.rshift(Value, 4) % 0x4)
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
