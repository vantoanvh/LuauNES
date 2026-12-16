--!optimize 2
--!native

--[[
	Mapper 288 (GKCX1 multicart), a port of MesenCE's Gkcx1: 32 KB PRG and 8 KB CHR banks decoded from
	the write address.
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
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		Cart.SelectPrgPage(0, Address // 8 % 0x4)
		Cart.SelectChrPage(0, Address % 0x8)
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
