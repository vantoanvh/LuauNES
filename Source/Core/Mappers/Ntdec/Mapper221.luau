--!optimize 2

--[[
	Mapper 221 (NTDEC N625092), a port of MesenCE's Mapper221: a mode register latched from the $8000-$BFFF
	write address (outer bank, NROM-128/256 or UNROM mode, mirroring) and an inner bank from $C000-$FFFF.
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
	local Mode = 0
	local PrgRegister = 0

	const function UpdateState()
		const OuterBank = bit32.rshift(bit32.band(Mode, 0xFC), 2)
		if bit32.btest(Mode, 0x02) then
			if bit32.btest(Mode, 0x0100) then
				Cart.SelectPrgPage(0, bit32.bor(OuterBank, PrgRegister))
				Cart.SelectPrgPage(1, bit32.bor(OuterBank, 0x07))
			else
				Cart.SelectPrgPage2x(0, bit32.bor(OuterBank, bit32.band(PrgRegister, 0x06)))
			end
		else
			Cart.SelectPrgPage(0, bit32.bor(OuterBank, PrgRegister))
			Cart.SelectPrgPage(1, bit32.bor(OuterBank, PrgRegister))
		end

		Cart.SetMirroringType(if bit32.btest(Mode, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		PrgRegister = 0
		Mode = 0

		Cart.SelectChrPage(0, 0)

		UpdateState()
	end

	const function WriteRegister(Address: number, _Value: number)
		const Register = bit32.band(Address, 0xC000)
		if Register == 0x8000 then
			Mode = Address
			UpdateState()
		elseif Register == 0xC000 then
			PrgRegister = Address % 0x8
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Mode)
		Write(PrgRegister)
	end

	const function Deserialize(Read: () -> number)
		Mode = Read()
		PrgRegister = Read()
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
