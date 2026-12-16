--!optimize 2
--!native

--[[
	Mapper 331 (12-in-1 multicart), a port of MesenCE's Bmc12in1: two 4 KB CHR registers whose low bits
	also pick the PRG bank, and a mode register with the outer bank, PRG mode and mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x1000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg0 = 0
	local Reg1 = 0
	local Mode = 0

	const function UpdateState()
		const Bank = Mode % 0x4 * 8
		Cart.SelectChrPage(0, Reg0 // 8 + Bank * 4)
		Cart.SelectChrPage(1, Reg1 // 8 + Bank * 4)
		if bit32.btest(Mode, 0x08) then
			Cart.SelectPrgPage2x(0, Bank + bit32.band(Reg0, 0x06))
		else
			Cart.SelectPrgPage(0, Bank + Reg0 % 0x8)
			Cart.SelectPrgPage(1, Bank + 0x07)
		end
		Cart.SetMirroringType(if bit32.btest(Mode, 0x04) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		Reg0 = 0
		Reg1 = 0
		Mode = 0
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE000)
		if Register == 0xA000 then
			Reg0 = Value
			UpdateState()
		elseif Register == 0xC000 then
			Reg1 = Value
			UpdateState()
		elseif Register == 0xE000 then
			Mode = Value % 0x10
			UpdateState()
		end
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
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
