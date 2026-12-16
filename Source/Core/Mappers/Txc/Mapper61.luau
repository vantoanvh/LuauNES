--!optimize 2

--[[
	Mapper 61, a port of MesenCE's Mapper61: the write address selects a 16 KB PRG bank (mirrored) or a
	32 KB bank, and the mirroring.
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
		const PrgPage = Address % 0x10 * 2 + bit32.rshift(Address, 5) % 0x2
		if bit32.btest(Address, 0x10) then
			Cart.SelectPrgPage(0, PrgPage)
			Cart.SelectPrgPage(1, PrgPage)
		else
			Cart.SelectPrgPage(0, bit32.band(PrgPage, 0xFE))
			Cart.SelectPrgPage(1, bit32.band(PrgPage, 0xFE) + 1)
		end

		Cart.SetMirroringType(if bit32.btest(Address, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 1)
	Cart.SelectChrPage(0, 0)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
