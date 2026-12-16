--!optimize 2
--!native

--[[
	Mapper 212, a port of MesenCE's Mapper212: address-latched PRG (16 KB or 32 KB) and CHR banks; reads of
	$6000-$7FFF with address bit 4 clear return bit 7 set.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Memory = Cart.Memory
	const PrgPage = Cart.PrgPage

	const function WriteRegister(Address: number, _Value: number)
		if bit32.btest(Address, 0x4000) then
			Cart.SelectPrgPage2x(0, bit32.band(Address, 0x06))
		else
			Cart.SelectPrgPage(0, Address % 0x8)
			Cart.SelectPrgPage(1, Address % 0x8)
		end

		Cart.SelectChrPage(0, Address % 0x8)
		Cart.SetMirroringType(if bit32.btest(Address, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	-- Register reads cover $6000-$FFFF (InternalReadRam: the mapped byte, 0 when unmapped)
	const function ReadRegister(Address: number): number
		const Base = PrgPage[bit32.rshift(Address, 8)]

		local Value = if Base >= 0 then buffer.readu8(Memory, Base + Address % 0x100) else 0

		if bit32.band(Address, 0xE010) == 0x6000 then
			Value = bit32.bor(Value, 0x80)
		end

		return Value
	end

	const function IsReadPlain(Address: number): boolean
		return bit32.band(Address, 0xE010) ~= 0x6000
	end

	const function Init()
		Cart.AddRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterRead)
		WriteRegister(0x8000, 0)
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
