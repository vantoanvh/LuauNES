--!optimize 2

--[[
	Mapper 290 (BMC-NTD-03), a port of MesenCE's BmcNtd03: the write address selects a 16 KB or 32 KB PRG
	bank, an 8 KB CHR bank and the mirroring; resets select bank 0.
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
		const Prg = bit32.band(bit32.rshift(Address, 10), 0x1E)
		const Chr = bit32.bor(bit32.rshift(bit32.band(Address, 0x0300), 5), Address % 0x8)
		if bit32.btest(Address, 0x80) then
			const Page = bit32.bor(Prg, bit32.rshift(Address, 6) % 0x2)
			Cart.SelectPrgPage(0, Page)
			Cart.SelectPrgPage(1, Page)
		else
			Cart.SelectPrgPage2x(0, bit32.band(Prg, 0xFE))
		end

		Cart.SelectChrPage(0, Chr)
		Cart.SetMirroringType(if bit32.btest(Address, 0x400) then Cartridge.Horizontal else Cartridge.Vertical)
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
