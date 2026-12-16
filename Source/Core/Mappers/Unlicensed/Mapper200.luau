--!optimize 2
--!native

--[[
	Mapper 200, a port of MesenCE's Mapper200: address bits 0-2 select a mirrored 16 KB PRG bank and the
	8 KB CHR bank, bit 3 the mirroring.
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

	const function WriteRegister(Address: number, _Value: number)
		const Bank = Address % 0x8

		Cart.SelectPrgPage(0, Bank)
		Cart.SelectPrgPage(1, Bank)
		Cart.SelectChrPage(0, Bank)

		Cart.SetMirroringType(if bit32.btest(Address, 0x08) then Cartridge.Vertical else Cartridge.Horizontal)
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
