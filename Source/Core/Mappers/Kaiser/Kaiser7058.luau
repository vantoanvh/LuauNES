--!optimize 2

--[[
	Mapper 171 (Kaiser KS7058), a port of MesenCE's Kaiser7058: fixed 32 KB PRG and two 4 KB CHR banks written
	at $F000-$FFFF (address bit 7 picks the bank).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		RegisterStart = 0xF000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF080)
		if Register == 0xF000 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0xF080 then
			Cart.SelectChrPage(1, Value)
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
