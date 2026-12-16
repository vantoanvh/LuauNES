--!optimize 2
--!native

--[[
	Mapper 225 (72-in-1 and similar multicarts), a port of MesenCE's Mapper225: the address selects the
	PRG bank (16 KB or 32 KB), the 8 KB CHR bank and the mirroring; bit 14 is the high bank bit of both.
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
		Cart.SelectPrgPage(1, 1)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		const HighBit = bit32.band(bit32.rshift(Address, 8), 0x40)
		const PrgPage = bit32.rshift(Address, 6) % 0x40 + HighBit

		if bit32.btest(Address, 0x1000) then
			Cart.SelectPrgPage(0, PrgPage)
			Cart.SelectPrgPage(1, PrgPage)
		else
			Cart.SelectPrgPage(0, bit32.band(PrgPage, 0xFE))
			Cart.SelectPrgPage(1, bit32.band(PrgPage, 0xFE) + 1)
		end

		Cart.SelectChrPage(0, Address % 0x40 + HighBit)

		Cart.SetMirroringType(if bit32.btest(Address, 0x2000) then Cartridge.Horizontal else Cartridge.Vertical)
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
