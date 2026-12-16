--!optimize 2

--[[
	Mapper 143 (Sachen SA-NROM), a port of MesenCE's Sachen_143: NROM with a protection read at
	$4100-$5FFF returning the inverted low address bits.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0x5FFF,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function ReadRegister(Address: number): number
		return bit32.bor(0x3F - Address % 0x40, 0x40)
	end

	-- Registers end at $5FFF
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 1)
	Cart.SelectChrPage(0, 0)

	return {
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
