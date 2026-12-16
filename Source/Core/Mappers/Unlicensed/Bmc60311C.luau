--!optimize 2
--!native

--[[
	Mapper 289 (60311C multicart), a port of MesenCE's Bmc60311C: mode and outer bank registers at
	$6000/$6001 and an inner bank latch at $8000-$FFFF (NROM-128, NROM-256 and UNROM modes).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local InnerPrg = 0
	local OuterPrg = 0
	local Mode = 0

	const function UpdateState()
		const Page = bit32.bor(OuterPrg, if bit32.btest(Mode, 0x04) then 0 else InnerPrg)
		const PrgMode = Mode % 0x4

		if PrgMode == 0 then
			-- NROM-128: the same 16 KB bank at $8000 and $C000
			Cart.SelectPrgPage(0, Page)
			Cart.SelectPrgPage(1, Page)
		elseif PrgMode == 1 then
			-- NROM-256: 32 KB bank
			Cart.SelectPrgPage2x(0, bit32.band(Page, 0xFE))
		elseif PrgMode == 2 then
			-- UNROM: inner bank 7 of the outer bank fixed at $C000
			Cart.SelectPrgPage(0, Page)
			Cart.SelectPrgPage(1, bit32.bor(OuterPrg, 7))
		end

		Cart.SetMirroringType(if bit32.btest(Mode, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		InnerPrg = 0
		OuterPrg = 0
		Mode = 0

		UpdateState()
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 then
			InnerPrg = Value % 0x8
			UpdateState()
		else
			const Register = bit32.band(Address, 0xE001)
			if Register == 0x6000 then
				Mode = Value % 0x10
				UpdateState()
			elseif Register == 0x6001 then
				OuterPrg = Value
				UpdateState()
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(InnerPrg)
		Write(OuterPrg)
		Write(Mode)
	end

	const function Deserialize(Read: () -> number)
		InnerPrg = Read()
		OuterPrg = Read()
		Mode = Read()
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
