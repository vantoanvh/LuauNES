--!optimize 2

--[[
	Mapper 242, a port of MesenCE's Mapper242: the write address selects the 32 KB PRG bank and the
	mirroring; resets return to bank 0 with vertical mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Reset(_SoftReset: boolean)
		Cart.SelectPrgPage(0, 0)
		Cart.SetMirroringType(Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, _Value: number)
		Cart.SetMirroringType(if bit32.btest(Address, 0x02) then Cartridge.Horizontal else Cartridge.Vertical)
		Cart.SelectPrgPage(0, bit32.rshift(Address, 3) % 0x10)
	end

	-- InitMapper
	Reset(false)
	Cart.SelectChrPage(0, 0)

	return {
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
