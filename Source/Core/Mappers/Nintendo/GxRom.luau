--!optimize 2
--!native

--[[
	Mapper 66 (GxROM), a port of MesenCE's GxRom: 32 KB PRG and 8 KB CHR banks from one register.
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
		Cart.SelectPrgPage(0, Cart.GetPowerOnByte() % 0x4)
		Cart.SelectChrPage(0, Cart.GetPowerOnByte() % 0x4)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x4)
		Cart.SelectChrPage(0, Value % 0x4)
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
