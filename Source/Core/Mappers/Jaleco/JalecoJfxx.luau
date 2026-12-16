--!optimize 2
--!native

--[[
	Jaleco JF-05..JF-10 (mapper 87) and mapper 101, a port of MesenCE's JalecoJfxx: fixed 32 KB PRG, 8 KB
	CHR bank from a register at $6000-$7FFF. Mapper 87 has the two bank bits swapped; mapper 101 uses the
	value as is.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0x7FFF,
	}
end

const function New(Cart: Cartridge.Cart, OrderedBits: boolean): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		if OrderedBits then
			Cart.SelectChrPage(0, Value)
		else
			Cart.SelectChrPage(0, Value % 0x2 * 2 + bit32.rshift(bit32.band(Value, 0x02), 1))
		end
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	New = New,
}
