--!optimize 2
--!native

--[[
	Mapper 255 (110-in-1 multicart), a port of MesenCE's Bmc255: PRG bank, PRG mode, CHR bank and
	mirroring decoded from the write address.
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
		const PrgBit = if bit32.btest(Address, 0x1000) then 0 else 1
		const Outer = bit32.band(bit32.rshift(Address, 8), 0x40)
		const Bank = Outer + bit32.rshift(Address, 6) % 0x40

		Cart.SelectPrgPage(0, Bank - bit32.band(Bank, PrgBit))
		Cart.SelectPrgPage(1, bit32.bor(Bank, PrgBit))
		Cart.SelectChrPage(0, Outer + Address % 0x40)
		Cart.SetMirroringType(if bit32.btest(Address, 0x2000) then Cartridge.Horizontal else Cartridge.Vertical)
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
