--!optimize 2

--[[
	Mapper 89 (Sunsoft-2 on Sunsoft-3 board), a port of MesenCE's Sunsoft89: 16 KB PRG, 8 KB CHR and
	one-screen mirroring from one register.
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
	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 4) % 0x8)
		Cart.SelectChrPage(0, Value % 0x8 + bit32.rshift(bit32.band(Value, 0x80), 4))
		Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
	end

	-- InitMapper
	Cart.SelectPrgPage(1, -1)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
