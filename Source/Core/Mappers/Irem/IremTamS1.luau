--!optimize 2
--!native

--[[
	Mapper 97 (Irem TAM-S1), a port of MesenCE's IremTamS1: last 16 KB PRG bank fixed at $8000, switchable
	bank at $C000, mirroring from bits 6-7.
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
		Cart.SelectPrgPage(0, -1)
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(1, Value % 0x10)
		const Mirroring = bit32.rshift(Value, 6)
		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.Vertical)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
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
