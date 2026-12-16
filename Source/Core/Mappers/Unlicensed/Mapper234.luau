--!optimize 2
--!native

--[[
	Mapper 234 (Maxi 15), a port of MesenCE's Mapper234: registers at $FF80-$FF9F (outer bank and mode,
	lockable) and $FFE8-$FFF8 (inner banks), latched by reads as well as writes (with bus conflicts).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0xFF80,
		RegisterEnd = 0xFF9F,
		AllowRegisterRead = true,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Memory = Cart.Memory
	const PrgPage = Cart.PrgPage

	local Reg0 = 0
	local Reg1 = 0

	const function UpdateState()
		if bit32.btest(Reg0, 0x40) then
			-- NINA-03 mode
			Cart.SelectPrgPage(0, bit32.band(Reg0, 0x0E) + Reg1 % 0x2)
			Cart.SelectChrPage(0, bit32.band(Reg0 * 4, 0x38) + bit32.rshift(Reg1, 4) % 0x8)
		else
			-- CNROM mode
			Cart.SelectPrgPage(0, Reg0 % 0x10)
			Cart.SelectChrPage(0, bit32.band(Reg0 * 4, 0x3C) + bit32.rshift(Reg1, 4) % 0x4)
		end

		Cart.SetMirroringType(if bit32.btest(Reg0, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0xFF9F then
			if Reg0 % 0x40 == 0 then
				Reg0 = Value
				UpdateState()
			end
		else
			Reg1 = bit32.band(Value, 0x71)
			UpdateState()
		end
	end

	-- Reads latch the byte read (InternalReadRam: the mapped byte, 0 when unmapped)
	const function ReadRegister(Address: number): number
		const Base = PrgPage[bit32.rshift(Address, 8)]
		const Value = if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0

		WriteRegister(Address, Value)

		return Value
	end

	const function IsReadPlain(Address: number): boolean
		return Address < 0xFF80 or (Address > 0xFF9F and Address < 0xFFE8) or Address > 0xFFF8
	end

	const function Init()
		Cart.AddRegisterRange(0xFFE8, 0xFFF8, Cartridge.RegisterAny)
		Reg0 = 0
		Reg1 = 0
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg0)
		Write(Reg1)
	end

	const function Deserialize(Read: () -> number)
		Reg0 = Read()
		Reg1 = Read()
	end

	return {
		Init = Init,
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
