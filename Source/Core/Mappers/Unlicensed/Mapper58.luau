--!optimize 2
--!native

--[[
	Mapper 58 (GK-192 multicarts), a port of MesenCE's Mapper58: the address selects the PRG bank (16 KB
	or 32 KB), the 8 KB CHR bank and the mirroring.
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
		const PrgBank = Address % 0x8

		if bit32.btest(Address, 0x40) then
			Cart.SelectPrgPage(0, PrgBank)
			Cart.SelectPrgPage(1, PrgBank)
		else
			Cart.SelectPrgPage2x(0, bit32.band(PrgBank, 0x06))
		end

		Cart.SelectChrPage(0, bit32.rshift(Address, 3) % 0x8)

		Cart.SetMirroringType(if bit32.btest(Address, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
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
