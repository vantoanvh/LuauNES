--!optimize 2

--[[
	Mapper 305 (Kaiser KS7031), a port of MesenCE's Kaiser7031: $8000-$FFFF holds the last 32 KB in reversed
	2 KB order; four registers select 2 KB PRG ROM banks at $6000-$7FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x800,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- Registers 0-3 at indices 1-4
	const Registers: { number } = table.create(4, 0)

	const function UpdateState()
		for Index = 0, 3 do
			Cart.SetCpuMemoryMapping(0x6000 + Index * 0x800, 0x67FF + Index * 0x800, Registers[Index + 1], Cartridge.PrgRom)
		end
	end

	const function Init()
		Cart.SetMirroringType(Cartridge.Vertical)
		for Index = 1, 4 do
			Registers[Index] = 0
		end
		for Slot = 0, 15 do
			Cart.SelectPrgPage(Slot, 15 - Slot)
		end
		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		Registers[bit32.rshift(Address, 11) % 0x4 + 1] = Value
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, 4 do
			Write(Registers[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 4 do
			Registers[Index] = Read()
		end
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
