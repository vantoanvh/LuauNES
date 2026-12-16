--!optimize 2
--!native

--[[
	Mapper 204, a port of MesenCE's Mapper204: address bits 0-2 select the 16 KB PRG banks and the 8 KB
	CHR bank (bank group 3 is a 32 KB bank), bit 4 the mirroring.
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
		const BitMask = bit32.band(Address, 0x06)
		const Page = BitMask + (if BitMask == 0x06 then 0 else Address % 0x2)

		Cart.SelectPrgPage(0, Page)
		Cart.SelectPrgPage(1, BitMask + (if BitMask == 0x06 then 1 else Address % 0x2))
		Cart.SelectChrPage(0, Page)
		Cart.SetMirroringType(if bit32.btest(Address, 0x10) then Cartridge.Horizontal else Cartridge.Vertical)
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
