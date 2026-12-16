--!optimize 2
--!native

--[[
	Mapper 349 (G-146 multicart), a port of MesenCE's BmcG146: PRG bank, PRG mode (NROM-128/256 or
	UNROM-like) and mirroring decoded from the write address.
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
		if bit32.btest(Address, 0x800) then
			-- MesenCE also ORs in addr & (bit 6 >> 6), a bit already part of addr & $1F
			Cart.SelectPrgPage(0, Address % 0x20)
			Cart.SelectPrgPage(1, bit32.band(Address, 0x18) + 0x07)
		elseif bit32.btest(Address, 0x40) then
			Cart.SelectPrgPage(0, Address % 0x20)
			Cart.SelectPrgPage(1, Address % 0x20)
		else
			Cart.SelectPrgPage2x(0, bit32.band(Address, 0x1E))
		end
		Cart.SetMirroringType(if bit32.btest(Address, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x8000, 0)
		Cart.SelectChrPage(0, 0)
	end

	return {
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
