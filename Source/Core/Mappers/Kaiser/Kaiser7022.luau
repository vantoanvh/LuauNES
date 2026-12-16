--!optimize 2

--[[
	Mapper 175 (Kaiser KS7022), a port of MesenCE's Kaiser7022: a bank register written at $A000 takes effect
	(16 KB PRG mirrored twice, 8 KB CHR) when $FFFC is read, i.e. on the reset vector fetch.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory

	local Register = 0

	const function Init()
		Register = 0
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
		Cart.AddRegisterRange(0xFFFC, 0xFFFC, Cartridge.RegisterAny)
		Cart.SelectPrgPage(0, 0)
	end

	const function ReadRegister(Address: number): number
		Cart.SelectChrPage(0, Register)
		Cart.SelectPrgPage(0, Register)
		Cart.SelectPrgPage(1, Register)

		-- BaseMapper::InternalReadRam
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function Reset(_SoftReset: boolean)
		Register = 0
		ReadRegister(0xFFFC)
	end

	const function IsReadPlain(Address: number): boolean
		return Address ~= 0xFFFC
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x8000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x04) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Address == 0xA000 then
			Register = Value % 0x10
		end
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
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
