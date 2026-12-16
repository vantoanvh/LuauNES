--!optimize 2
--!native

--[[
	Mapper 229 (31-in-1), a port of MesenCE's Mapper229: the address selects the 8 KB CHR bank, a mirrored
	16 KB PRG bank (32 KB bank 0 for game 0 and 1) and the mirroring.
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
		Cart.SelectChrPage(0, Address % 0x100)

		if not bit32.btest(Address, 0x1E) then
			Cart.SelectPrgPage2x(0, 0)
		else
			Cart.SelectPrgPage(0, Address % 0x20)
			Cart.SelectPrgPage(1, Address % 0x20)
		end

		Cart.SetMirroringType(if bit32.btest(Address, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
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
