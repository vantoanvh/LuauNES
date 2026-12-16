--!optimize 2
--!native

--[[
	Mapper 94 (UN1ROM), a port of MesenCE's UnRom_94: 16 KB PRG bank at $8000 from bits 2-4, last bank
	fixed at $C000.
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
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 2) % 0x8)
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
