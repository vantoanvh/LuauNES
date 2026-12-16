--!optimize 2

--[[
	Mapper 174 (NTDEC 5-in-1), a port of MesenCE's Mapper174: the write address selects a 16 KB (mirrored) or
	32 KB PRG bank, an 8 KB CHR bank and the mirroring.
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
	const function WriteRegister(Address: number, _Value: number)
		const PrgBank = bit32.rshift(Address, 4) % 0x8
		if bit32.btest(Address, 0x80) then
			Cart.SelectPrgPage2x(0, bit32.band(PrgBank, 0xFE))
		else
			Cart.SelectPrgPage(0, PrgBank)
			Cart.SelectPrgPage(1, PrgBank)
		end
		Cart.SelectChrPage(0, bit32.rshift(Address, 1) % 0x8)

		Cart.SetMirroringType(if bit32.btest(Address, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		WriteRegister(0x8000, 0)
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
