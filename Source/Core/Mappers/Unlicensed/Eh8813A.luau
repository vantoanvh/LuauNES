--!optimize 2
--!native

--[[
	Mapper 519 (EH8813A multicart), a port of MesenCE's Eh8813A: PRG bank and mode decoded from the write
	address, CHR bank from the value; one mode reads the DIP switches into the low address bits.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
		DipSwitchCount = 4,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const PrgPage = Cart.PrgPage
	const Memory = Cart.Memory

	local AlterReadAddress = false

	-- MesenCE's InternalReadRam: the mapped byte, 0 when unmapped
	const function InternalReadRam(Address: number): number
		const Base = PrgPage[Address // 256]
		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 256) else 0
	end

	const function Init()
		Cart.SetMirroringType(Cartridge.Vertical)
	end

	const function ReadRegister(Address: number): number
		if AlterReadAddress then
			return InternalReadRam(bit32.band(Address, 0xFFF0) + Cart.GetDipSwitches())
		end
		return InternalReadRam(Address)
	end

	const function IsReadPlain(Address: number): boolean
		return Address < 0x8000 or not AlterReadAddress
	end

	const function WriteRegister(Address: number, Value: number)
		if not bit32.btest(Address, 0x0100) then
			AlterReadAddress = bit32.btest(Address, 0x40)

			if bit32.btest(Address, 0x80) then
				Cart.SelectPrgPage(0, Address % 0x8)
				Cart.SelectPrgPage(1, Address % 0x8)
			else
				Cart.SelectPrgPage2x(0, bit32.band(Address, 0x06))
			end

			Cart.SelectChrPage(0, Value % 0x10)
		end
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x8000, 0)
		AlterReadAddress = false
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if AlterReadAddress then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		AlterReadAddress = Read() ~= 0
	end

	return {
		Init = Init,
		Reset = Reset,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
