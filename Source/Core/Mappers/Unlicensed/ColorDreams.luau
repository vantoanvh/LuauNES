--!optimize 2
--!native

--[[
	Mappers 11 (Color Dreams) and 144 (AGCI 50282), a port of MesenCE's ColorDreams: 32 KB PRG and 8 KB
	CHR banks in one register with bus conflicts; on mapper 144 the ROM's bit 0 always wins the conflict.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsMapper144 = Cart.Info.MapperId == 144

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		local RegisterValue = Value

		if IsMapper144 then
			RegisterValue = bit32.bor(RegisterValue, Cart.InternalRead(Address) % 0x2)
		end

		Cart.SelectPrgPage(0, RegisterValue % 0x10)
		Cart.SelectChrPage(0, RegisterValue // 0x10 % 0x10)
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
