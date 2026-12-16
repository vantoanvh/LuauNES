--!optimize 2

--[[
	Mapper 307 (Kaiser KS7037), a port of MesenCE's Kaiser7037: MMC3-like register select/data pair choosing
	two 8 KB PRG banks and per-nametable mirroring, with 4 KB work RAM pages at $6000 and $B000.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x1000,
		ChrPageSize = 0x2000,
		WorkRamPageSize = 0x1000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- Registers 0-7 at indices 1-8
	const Registers: { number } = table.create(8, 0)

	local CurrentRegister = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x6FFF, 0, Cartridge.WorkRam)
		Cart.SetCpuMemoryMapping(0x7000, 0x7FFF, 15, Cartridge.PrgRom)
		Cart.SelectPrgPage2x(0, Registers[7] * 2)
		Cart.SelectPrgPage(2, -4)
		Cart.SelectPrgPage(3, 1, Cartridge.WorkRam)
		Cart.SelectPrgPage2x(2, Registers[8] * 2)
		Cart.SelectPrgPage2x(3, -2)
		Cart.SetNametables(Registers[3] % 0x2, Registers[5] % 0x2, Registers[4] % 0x2, Registers[6] % 0x2)
	end

	const function Init()
		for Index = 1, 8 do
			Registers[Index] = 0
		end
		CurrentRegister = 0

		Cart.SelectChrPage(0, 0)
		Cart.RemoveRegisterRange(0xA000, 0xBFFF)

		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			CurrentRegister = Value % 0x8
		elseif Register == 0x8001 then
			Registers[CurrentRegister + 1] = Value
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, 8 do
			Write(Registers[Index])
		end
		Write(CurrentRegister)
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 8 do
			Registers[Index] = Read()
		end
		CurrentRegister = Read()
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
