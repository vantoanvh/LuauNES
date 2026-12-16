--!optimize 2
--!native

--[[
	Mapper 244, a port of MesenCE's Mapper244: writes select the 32 KB PRG bank or the 8 KB CHR bank
	through scrambling tables.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- MesenCE's _lutPrg[4][4] and _lutChr[8][8], row-major
const PrgLut = { 0, 1, 2, 3, 3, 2, 1, 0, 0, 2, 1, 3, 3, 1, 2, 0 }
const ChrLut = {
	0, 1, 2, 3, 4, 5, 6, 7,
	0, 2, 1, 3, 4, 6, 5, 7,
	0, 1, 4, 5, 2, 3, 6, 7,
	0, 4, 1, 5, 2, 6, 3, 7,
	0, 4, 2, 6, 1, 5, 3, 7,
	0, 2, 4, 6, 1, 3, 5, 7,
	7, 6, 5, 4, 3, 2, 1, 0,
	7, 6, 5, 4, 3, 2, 1, 0,
}

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		if bit32.btest(Value, 0x08) then
			Cart.SelectChrPage(0, ChrLut[bit32.rshift(Value, 4) % 0x8 * 8 + Value % 0x8 + 1])
		else
			Cart.SelectPrgPage(0, PrgLut[bit32.rshift(Value, 4) % 0x4 * 4 + Value % 0x4 + 1])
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
