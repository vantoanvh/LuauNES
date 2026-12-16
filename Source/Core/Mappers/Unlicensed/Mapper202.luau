--!optimize 2
--!native

--[[
	Mapper 202, a port of MesenCE's Mapper202: address bits 1-3 select the PRG and CHR banks; with bits 0
	and 3 set the PRG bank is 32 KB, else a mirrored 16 KB bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgMode1 = false

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		const Bank = bit32.rshift(Address, 1) % 0x8

		PrgMode1 = bit32.band(Address, 0x09) == 0x09

		Cart.SelectChrPage(0, Bank)
		Cart.SelectPrgPage(0, Bank)
		Cart.SelectPrgPage(1, if PrgMode1 then Bank + 1 else Bank)

		Cart.SetMirroringType(if bit32.btest(Address, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if PrgMode1 then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		PrgMode1 = Read() ~= 0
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
