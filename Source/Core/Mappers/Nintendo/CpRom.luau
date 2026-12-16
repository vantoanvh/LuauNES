--!optimize 2
--!native

--[[
	Mapper 13 (CPROM), a port of MesenCE's CpRom: fixed 32 KB PRG, 16 KB CHR RAM with the upper 4 KB
	switchable.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		ChrRamSize = 0x4000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
		Cart.SetMirroringType(Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 then
			Cart.SelectChrPage(1, Value % 0x4)
		end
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
