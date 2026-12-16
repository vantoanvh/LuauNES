--!optimize 2
--!native

--[[
	Mapper 7 (AxROM): 32 KB switchable PRG and one-screen mirroring select.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = Info.SubMapperId == 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value % 0x10)
		Cart.SetMirroringType(if bit32.btest(Value, 0x10) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
	end

	const function Init()
		Cart.SelectChrPage(0, 0)
		WriteRegister(0, Cart.GetPowerOnByte())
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
