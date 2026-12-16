--!optimize 2
--!native

--[[
	NINA-03/NINA-06 (mappers 79 and 146), a port of MesenCE's Nina03_06: a register at $4100-$5FFF (address
	bit 8 set) selects the 32 KB PRG and 8 KB CHR banks.

	New(Cart, MulticartMode) is MesenCE's constructor; the multicart mode (mapper 113) adds bank bits and
	mirroring control (Nina03_06Multicart).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0x5FFF,
	}
end

const function New(Cart: Cartridge.Cart, MulticartMode: boolean): Cartridge.Hooks
	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0xE100) == 0x4100 then
			if MulticartMode then
				-- Mapper 113
				Cart.SelectPrgPage(0, bit32.rshift(Value, 3) % 0x8)
				Cart.SelectChrPage(0, Value % 0x8 + bit32.band(bit32.rshift(Value, 3), 0x08))
				Cart.SetMirroringType(if bit32.btest(Value, 0x80) then Cartridge.Vertical else Cartridge.Horizontal)
			else
				Cart.SelectPrgPage(0, bit32.rshift(Value, 3) % 0x2)
				Cart.SelectChrPage(0, Value % 0x8)
			end
		end
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return New(Cart, false)
end

return {
	Configure = Configure,
	Create = Create,
	New = New,
}
