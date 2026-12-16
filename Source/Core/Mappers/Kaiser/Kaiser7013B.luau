--!optimize 2

--[[
	Mapper 312 (Kaiser KS7013B), a port of MesenCE's Kaiser7013B: writes to $6000-$7FFF select the 16 KB PRG
	bank at $8000, writes to $8000-$FFFF the mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
		Cart.SetMirroringType(Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			Cart.SelectPrgPage(0, Value)
		else
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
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
