--!optimize 2

--[[
	Mapper 324 (Farid's UNROM 8-in-1), a port of MesenCE's FaridUnrom: UNROM with an outer 128 KB bank
	latched on a rising bit 7 until the lock bit is set; soft resets keep the outer bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Register = 0

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 7)

		Cart.SelectChrPage(0, 0)
	end

	const function Reset(SoftReset: boolean)
		Register = if SoftReset then bit32.band(Register, 0x87) else 0
	end

	const function WriteRegister(_Address: number, Value: number)
		const Locked = bit32.btest(Register, 0x08)
		if not Locked and not bit32.btest(Register, 0x80) and bit32.btest(Value, 0x80) then
			-- Latch the outer bank bits
			Register = bit32.bor(bit32.band(Register, 0x87), bit32.band(Value, 0x78))
		end
		Register = bit32.bor(bit32.band(Register, 0x78), bit32.band(Value, 0x87))

		const Outer = bit32.rshift(bit32.band(Register, 0x70), 1)

		Cart.SelectPrgPage(0, bit32.bor(Register % 0x8, Outer))
		Cart.SelectPrgPage(1, bit32.bor(0x07, Outer))
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Register)
	end

	const function Deserialize(Read: () -> number)
		Register = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
