--!optimize 2
--!native

--[[
	Mapper 86 (Jaleco JF-13), a port of MesenCE's JalecoJf13: 32 KB PRG and 8 KB CHR banks from a register
	at $6000-$6FFF ($7000 speech audio is not emulated, as in MesenCE).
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
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0x7000) == 0x6000 then
			Cart.SelectPrgPage(0, bit32.rshift(bit32.band(Value, 0x30), 4))
			Cart.SelectChrPage(0, Value % 0x4 + bit32.band(bit32.rshift(Value, 4), 0x04))
		end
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
