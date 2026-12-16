--!optimize 2

--[[
	Mapper 133 (Sachen SA-72008), a port of MesenCE's Sachen_133: writes to $4100-$41FF (mask $6100)
	select the 32 KB PRG and 8 KB CHR banks.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0x6100) == 0x4100 then
			Cart.SelectPrgPage(0, bit32.rshift(Value, 2) % 0x2)
			Cart.SelectChrPage(0, Value % 0x4)
		end
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)
	Cart.SelectChrPage(0, 0)

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
