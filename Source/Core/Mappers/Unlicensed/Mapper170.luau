--!optimize 2
--!native

--[[
	Mapper 170, a port of MesenCE's Mapper170: NROM-like banking with a protection latch written at $6502
	or $7000 and read back (bit 7) at $7001 or $7777.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x7000,
		RegisterEnd = 0x7001,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Latch = 0

	const function Init()
		Latch = 0

		Cart.RemoveRegisterRange(0x7000, 0x7000, Cartridge.RegisterRead)
		Cart.RemoveRegisterRange(0x7001, 0x7001, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x6502, 0x6502, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x7777, 0x7777, Cartridge.RegisterRead)

		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		Latch = 0
	end

	const function WriteRegister(_Address: number, Value: number)
		Latch = bit32.band(Value * 2, 0x80)
	end

	const function ReadRegister(Address: number): number
		return Latch + bit32.rshift(Address, 8) % 0x80
	end

	const function IsReadPlain(Address: number): boolean
		return Address ~= 0x7001 and Address ~= 0x7777
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Latch)
	end

	const function Deserialize(Read: () -> number)
		Latch = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
