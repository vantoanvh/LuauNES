--!optimize 2

--[[
	Mapper 299 (BMC-11160), a port of MesenCE's Bmc11160: one register selects the 32 KB PRG bank, the
	8 KB CHR bank within it and the mirroring; resets write 0 to it.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(_Address: number, Value: number)
		const Bank = bit32.rshift(Value, 4) % 0x8
		Cart.SelectPrgPage(0, Bank)
		Cart.SelectChrPage(0, Bank * 4 + Value % 0x4)
		Cart.SetMirroringType(if bit32.btest(Value, 0x80) then Cartridge.Vertical else Cartridge.Horizontal)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x8000, 0)
	end

	return {
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
