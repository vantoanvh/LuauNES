--!optimize 2
--!native

--[[
	Mapper 59 (D1038), a port of MesenCE's UnlD1038: the address selects the PRG bank (16 KB or 32 KB), the
	8 KB CHR bank and the mirroring; address bit 8 makes $8000-$FFFF read the DIP switches.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
		DipSwitchCount = 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Memory = Cart.Memory
	const PrgPage = Cart.PrgPage

	local ReturnDipSwitch = false

	const function WriteRegister(Address: number, _Value: number)
		if bit32.btest(Address, 0x80) then
			Cart.SelectPrgPage(0, bit32.rshift(bit32.band(Address, 0x70), 4))
			Cart.SelectPrgPage(1, bit32.rshift(bit32.band(Address, 0x70), 4))
		else
			Cart.SelectPrgPage2x(0, bit32.rshift(bit32.band(Address, 0x60), 4))
		end

		Cart.SelectChrPage(0, Address % 0x8)
		Cart.SetMirroringType(if bit32.btest(Address, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		ReturnDipSwitch = bit32.btest(Address, 0x100)
	end

	const function ReadRegister(Address: number): number
		if ReturnDipSwitch then
			return Cart.GetDipSwitches()
		end

		-- InternalReadRam: the mapped byte, 0 when unmapped
		const Base = PrgPage[bit32.rshift(Address, 8)]

		return if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0
	end

	-- Register reads cover $8000-$FFFF
	const function IsReadPlain(Address: number): boolean
		return Address < 0x8000 or not ReturnDipSwitch
	end

	const function Init()
		ReturnDipSwitch = false
		WriteRegister(0x8000, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if ReturnDipSwitch then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		ReturnDipSwitch = Read() ~= 0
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
