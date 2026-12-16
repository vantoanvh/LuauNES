--!optimize 2
--!native

--[[
	Mapper 320 (830425C-4391T multicart), a port of MesenCE's Bmc830425C4391T: an inner bank latch and
	an outer bank/mode register at $F0E0-$F0FF (UNROM and UOROM modes).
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
	local InnerReg = 0
	local OuterReg = 0
	local PrgMode = 0

	const function UpdateState()
		const Outer = OuterReg * 8
		if PrgMode ~= 0 then
			-- UNROM mode
			Cart.SelectPrgPage(0, InnerReg % 0x8 + Outer)
			Cart.SelectPrgPage(1, 0x07 + Outer)
		else
			-- UOROM mode
			Cart.SelectPrgPage(0, bit32.bor(InnerReg, Outer))
			Cart.SelectPrgPage(1, bit32.bor(0x0F, Outer))
		end
	end

	const function Init()
		InnerReg = 0
		OuterReg = 0
		PrgMode = 0

		Cart.SelectChrPage(0, 0)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		InnerReg = Value % 0x10
		if bit32.band(Address, 0xFFE0) == 0xF0E0 then
			OuterReg = Address % 0x10
			PrgMode = bit32.rshift(Address, 4) % 0x2
		end
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(InnerReg)
		Write(OuterReg)
		Write(PrgMode)
	end

	const function Deserialize(Read: () -> number)
		InnerReg = Read()
		OuterReg = Read()
		PrgMode = Read()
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
