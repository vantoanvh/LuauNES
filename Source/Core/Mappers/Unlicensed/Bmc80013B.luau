--!optimize 2
--!native

--[[
	Mapper 274 (80013-B multicart), a port of MesenCE's Bmc80013B: an inner bank/mirroring register and
	an outer bank register whose address also sets the $8000 PRG mode.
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
	local Reg0 = 0
	local Reg1 = 0
	local Mode = 0

	const function UpdateState()
		if bit32.btest(Mode, 0x02) then
			Cart.SelectPrgPage(0, Reg0 % 0x10 + bit32.band(Reg1, 0x70))
		else
			Cart.SelectPrgPage(0, Reg0 % 0x4)
		end

		Cart.SelectPrgPage(1, Reg1 % 0x80)
		Cart.SetMirroringType(if bit32.btest(Reg0, 0x10) then Cartridge.Vertical else Cartridge.Horizontal)
	end

	const function Init()
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		Reg0 = 0
		Reg1 = 0
		Mode = 0
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.rshift(Address, 13) % 0x4
		if Register == 0 then
			Reg0 = Value
		else
			Reg1 = Value
			Mode = Register
		end
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Reg0)
		Write(Reg1)
		Write(Mode)
	end

	const function Deserialize(Read: () -> number)
		Reg0 = Read()
		Reg1 = Read()
		Mode = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
