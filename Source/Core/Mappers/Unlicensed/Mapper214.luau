--!optimize 2
--!native

--[[
	Mapper 214, a port of MesenCE's Mapper214: address bits 2-3 select a mirrored 16 KB PRG bank, bits 0-1
	the 8 KB CHR bank.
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
		Cart.SelectChrPage(0, Address % 0x4)
		Cart.SelectPrgPage(0, bit32.rshift(Address, 2) % 0x4)
		Cart.SelectPrgPage(1, bit32.rshift(Address, 2) % 0x4)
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
