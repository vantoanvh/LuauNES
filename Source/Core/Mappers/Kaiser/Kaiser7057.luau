--!optimize 2

--[[
	Mapper 302 (Kaiser KS7057), a port of MesenCE's Kaiser7057: eight nibble-written registers selecting 2 KB
	PRG banks at $6000-$7FFF and $8000-$9FFF; $A000-$FFFF is fixed.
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
	-- Registers 0-7 at indices 1-8
	const Registers: { number } = table.create(8, 0)

	const function UpdateState()
		for Index = 0, 3 do
			Cart.SetCpuMemoryMapping(0x6000 + 0x800 * Index, 0x67FF + 0x800 * Index, Registers[Index + 5], Cartridge.PrgRom)
			Cart.SelectPrgPage(Index, Registers[Index + 1])
		end
		Cart.SelectPrgPage4x(1, 0x34)
		Cart.SelectPrgPage4x(2, 0x38)
		Cart.SelectPrgPage4x(3, 0x3C)
	end

	const function UpdatePrgRegister(Index: number, Value: number, Low: boolean)
		if Low then
			Registers[Index] = bit32.band(Registers[Index], 0xF0) + Value % 0x10
		else
			Registers[Index] = Registers[Index] % 0x10 + (Value % 0x10) * 0x10
		end
		UpdateState()
	end

	const function Init()
		for Index = 1, 8 do
			Registers[Index] = 0
		end
		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Low = Address % 0x2 == 0
		const Register = bit32.band(Address, 0xF002)
		if Register == 0x8000 or Register == 0x8002 or Register == 0x9000 or Register == 0x9002 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Vertical else Cartridge.Horizontal)
		elseif Register == 0xB000 then
			UpdatePrgRegister(1, Value, Low)
		elseif Register == 0xB002 then
			UpdatePrgRegister(2, Value, Low)
		elseif Register == 0xC000 then
			UpdatePrgRegister(3, Value, Low)
		elseif Register == 0xC002 then
			UpdatePrgRegister(4, Value, Low)
		elseif Register == 0xD000 then
			UpdatePrgRegister(5, Value, Low)
		elseif Register == 0xD002 then
			UpdatePrgRegister(6, Value, Low)
		elseif Register == 0xE000 then
			UpdatePrgRegister(7, Value, Low)
		elseif Register == 0xE002 then
			UpdatePrgRegister(8, Value, Low)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, 8 do
			Write(Registers[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 8 do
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
