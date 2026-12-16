--!optimize 2
--!native

--[[
	Mapper 179 (Henggedianzi), a port of MesenCE's Henggedianzi179: the 32 KB PRG bank register at
	$5000-$5FFF and the mirroring register at $8000-$FFFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterWrite)
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		else
			Cart.SelectPrgPage(0, Value // 2)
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
