--!optimize 2

--[[
	Mapper 29 (Sealie Computing RET-CUFROM), a port of MesenCE's SealieComputing: one register selecting a
	16 KB PRG bank at $8000 and an 8 KB bank of the 32 KB CHR RAM; 8 KB work RAM at $6000.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x2000,
		ChrRamSize = 0x8000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(1, -1)
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam, Cartridge.ReadWrite)
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectChrPage(0, Value % 0x4)
		Cart.SelectPrgPage(0, bit32.rshift(Value, 2) % 0x8)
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
