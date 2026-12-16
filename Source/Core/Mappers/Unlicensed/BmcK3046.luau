--!optimize 2
--!native

--[[
	Mapper 336 (K-3046 multicart), a port of MesenCE's BmcK3046: UNROM with an outer 128 KB bank in the
	same register.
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
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 7)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		const Outer = bit32.band(Value, 0x38)
		Cart.SelectPrgPage(0, Outer + Value % 0x8)
		Cart.SelectPrgPage(1, Outer + 7)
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
