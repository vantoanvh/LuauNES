--!optimize 2
--!native

--[[
	UNIF 255in1, a port of MesenCE's Unl255in1: address bits 2-3 select the 32 KB PRG bank, bits 0-2 the
	8 KB CHR bank.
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
	const function WriteRegister(Address: number, _Value: number)
		Cart.SelectChrPage(0, Address % 0x8)
		Cart.SelectPrgPage(0, bit32.rshift(Address, 2) % 0x4)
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
