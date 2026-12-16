--!optimize 2
--!native

--[[
	Mapper 261 (810544-C-A1 multicart), a port of MesenCE's Bmc810544CA1: PRG bank and mode, CHR bank
	and mirroring decoded from the write address.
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
		const Bank = bit32.band(bit32.rshift(Address, 6), 0xFFFE)
		if bit32.btest(Address, 0x40) then
			Cart.SelectPrgPage2x(0, Bank)
		else
			const Page = Bank + bit32.rshift(Address, 5) % 0x2
			Cart.SelectPrgPage(0, Page)
			Cart.SelectPrgPage(1, Page)
		end
		Cart.SelectChrPage(0, Address % 0x10)
		Cart.SetMirroringType(if bit32.btest(Address, 0x10) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x8000, 0)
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
