--!optimize 2

--[[
	Mapper 125 (LH32), a port of MesenCE's Lh32: $6000 selects the 8 KB PRG bank shown at $6000-$7FFF;
	$C000-$DFFF is work RAM.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0x6000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgReg = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg, Cartridge.PrgRom)
	end

	const function WriteRegister(_Address: number, Value: number)
		PrgReg = Value
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgReg)
	end

	const function Deserialize(Read: () -> number)
		PrgReg = Read()
	end

	-- InitMapper
	PrgReg = 0
	Cart.SelectChrPage(0, 0)
	Cart.SelectPrgPage(0, -4)
	Cart.SelectPrgPage(1, -3)
	Cart.SelectPrgPage(2, 0, Cartridge.WorkRam)
	Cart.SelectPrgPage(3, -1)
	UpdateState()

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
