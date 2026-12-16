--!optimize 2
--!native

--[[
	Mapper 246 (G0151-1), a port of MesenCE's Mapper246: registers at $6000-$67FF select four 8 KB PRG
	banks and four 2 KB CHR banks; reset maps the last PRG bank at $E000.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0800,
		RegisterStart = 0x6000,
		RegisterEnd = 0x67FF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(3, 0xFF)
	end

	const function Reset(_SoftReset: boolean)
		Cart.SelectPrgPage(3, 0xFF)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address % 0x8 <= 0x3 then
			Cart.SelectPrgPage(Address % 0x4, Value)
		else
			Cart.SelectChrPage(Address % 0x4, Value)
		end
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
