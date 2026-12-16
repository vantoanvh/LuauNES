--!optimize 2
--!native

--[[
	Mapper 140 (Jaleco JF-11/JF-14), a port of MesenCE's JalecoJf11_14: 32 KB PRG and 8 KB CHR banks from
	a register at $6000-$7FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0x7FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x4)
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
