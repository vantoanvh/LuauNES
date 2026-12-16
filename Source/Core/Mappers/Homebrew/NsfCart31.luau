--!optimize 2

--[[
	Mapper 31 (NSF cart), a port of MesenCE's NsfCart31: eight 4 KB PRG banks selected by writes to
	$5000-$5FFF (the address's low 3 bits pick the slot).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x1000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, Value: number)
		Cart.SelectPrgPage(Address % 0x8, Value)
	end

	const function Init()
		WriteRegister(0x5FFF, 0xFF)

		Cart.SelectChrPage(0, 0)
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
