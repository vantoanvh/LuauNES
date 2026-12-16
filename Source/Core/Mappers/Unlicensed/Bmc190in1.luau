--!optimize 2
--!native

--[[
	Mapper 300 (190-in-1 multicart), a port of MesenCE's Bmc190in1: one register selecting the same
	16 KB PRG bank in both halves, the 8 KB CHR bank and the mirroring.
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
	const function WriteRegister(_Address: number, Value: number)
		const Bank = Value // 4 % 0x8
		Cart.SelectPrgPage(0, Bank)
		Cart.SelectPrgPage(1, Bank)
		Cart.SelectChrPage(0, Bank)
		Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		WriteRegister(0x8000, 0)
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
