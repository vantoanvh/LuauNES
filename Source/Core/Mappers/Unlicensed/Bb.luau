--!optimize 2
--!native

--[[
	Mapper 108 (Bubble Bobble / ProWres FDS conversions), a port of MesenCE's Bb: fixed 32 KB PRG at
	$8000, a switchable 8 KB PRG ROM bank at $6000 and an 8 KB CHR bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgReg = 0
	local ChrReg = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg, Cartridge.PrgRom)
		Cart.SelectChrPage(0, ChrReg)
	end

	const function Init()
		-- uint8_t -1
		PrgReg = 0xFF
		ChrReg = 0
		Cart.SelectPrgPage4x(0, -4)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0x9000) == 0x8000 or Address >= 0xF000 then
			-- A version of Bubble Bobble expects writes to $F000+ to switch the PRG banks
			PrgReg = Value
			ChrReg = Value
		else
			-- ProWres
			ChrReg = Value % 0x2
		end
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgReg)
		Write(ChrReg)
	end

	const function Deserialize(Read: () -> number)
		PrgReg = Read()
		ChrReg = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
