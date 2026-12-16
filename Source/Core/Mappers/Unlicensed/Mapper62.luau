--!optimize 2
--!native

--[[
	Mapper 62 (Super 700-in-1), a port of MesenCE's Mapper62: the address selects the PRG bank (16 KB or
	32 KB) and the CHR bank high bits, the value the CHR bank low bits.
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

	const function Reset(SoftReset: boolean)
		if SoftReset then
			Cart.SelectPrgPage(0, 0)
			Cart.SelectPrgPage(1, 1)
			Cart.SelectChrPage(0, 0)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const PrgPage = bit32.rshift(bit32.band(Address, 0x3F00), 8) + bit32.band(Address, 0x40)
		const ChrPage = Address % 0x20 * 4 + Value % 0x4

		if bit32.btest(Address, 0x20) then
			Cart.SelectPrgPage(0, PrgPage)
			Cart.SelectPrgPage(1, PrgPage)
		else
			Cart.SelectPrgPage(0, bit32.band(PrgPage, 0xFE))
			Cart.SelectPrgPage(1, bit32.band(PrgPage, 0xFE) + 1)
		end

		Cart.SelectChrPage(0, ChrPage)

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
