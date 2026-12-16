--!optimize 2
--!native

--[[
	Mapper 78 (Jaleco JF-16), a port of MesenCE's JalecoJf16: 16 KB PRG at $8000 (last bank fixed at
	$C000), 8 KB CHR and one-screen mirroring from one register (with bus conflicts); submapper 3 (Holy
	Diver) selects horizontal/vertical mirroring instead.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsHolyDiver = Cart.Info.SubMapperId == 3

	const function Init()
		Cart.SelectPrgPage(0, Cart.GetPowerOnByte())
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, Cart.GetPowerOnByte())
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value % 0x8)
		Cart.SelectChrPage(0, bit32.rshift(Value, 4) % 0x10)
		const MirroringBit = bit32.btest(Value, 0x08)
		if IsHolyDiver then
			Cart.SetMirroringType(if MirroringBit then Cartridge.Vertical else Cartridge.Horizontal)
		else
			Cart.SetMirroringType(if MirroringBit then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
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
