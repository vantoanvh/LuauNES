--!optimize 2
--!native

--[[
	Mapper 240, a port of MesenCE's Mapper240: a register at $4020-$5FFF selects the 32 KB PRG bank (high
	nibble) and the 8 KB CHR bank (low nibble).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4020,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x10)
		Cart.SelectChrPage(0, Value % 0x10)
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
