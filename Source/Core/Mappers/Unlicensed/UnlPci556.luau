--!optimize 2
--!native

--[[
	Mapper 38 (PCI556), a port of MesenCE's UnlPci556: a register at $7000-$7FFF selects the 32 KB PRG bank
	(bits 0-1) and the 8 KB CHR bank (bits 2-3).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x7000,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value % 0x4)
		Cart.SelectChrPage(0, bit32.rshift(Value, 2) % 0x4)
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
