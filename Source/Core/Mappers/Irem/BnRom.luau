--!optimize 2
--!native

--[[
	BNROM (mapper 34 submapper 2, or submapper 0 without CHR ROM), a port of MesenCE's BnRom: 32 KB PRG
	banks from an 8-bit register (with bus conflicts), 8 KB CHR.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, Cart.GetPowerOnByte())
		Cart.SelectChrPage(0, 0)
	end

	-- The original board connects 2 bits; emulators are recommended to allow all 8 (up to 8 MB PRG)
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value)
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
