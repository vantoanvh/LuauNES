--!optimize 2
--!native

--[[
	Jaleco JF-17 (mapper 72) and JF-19 (mapper 92), a port of MesenCE's JalecoJf17_19: PRG and CHR banks
	latched on the rising edge of their register bits 7 and 6 (with bus conflicts). JF-17 switches the
	16 KB bank at $8000, JF-19 the one at $C000. The audio bits are not emulated, as in MesenCE.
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

const function New(Cart: Cartridge.Cart, Jf19Mode: boolean): Cartridge.Hooks
	local PrgFlag = false
	local ChrFlag = false

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(_Address: number, Value: number)
		const PrgBit = bit32.btest(Value, 0x80)
		const ChrBit = bit32.btest(Value, 0x40)

		if not PrgFlag and PrgBit then
			if Jf19Mode then
				Cart.SelectPrgPage(1, Value % 0x10)
			else
				Cart.SelectPrgPage(0, Value % 0x8)
			end
		end

		if not ChrFlag and ChrBit then
			Cart.SelectChrPage(0, Value % 0x10)
		end

		PrgFlag = PrgBit
		ChrFlag = ChrBit
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if PrgFlag then 1 else 0)
		Write(if ChrFlag then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		PrgFlag = Read() ~= 0
		ChrFlag = Read() ~= 0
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
	New = New,
}
