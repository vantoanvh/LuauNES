--!optimize 2
--!native

--[[
	Mapper 231 (20-in-1), a port of MesenCE's Mapper231: the address selects two 16 KB PRG banks (the first
	with bit 0 cleared) and the mirroring; reset returns to bank 0.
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
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		const PrgBank = bit32.rshift(Address, 5) % 0x2 + bit32.band(Address, 0x1E)

		Cart.SelectPrgPage(0, bit32.band(PrgBank, 0x1E))
		Cart.SelectPrgPage(1, PrgBank)
		Cart.SetMirroringType(if bit32.btest(Address, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
