--!optimize 2
--!native

--[[
	Mapper 314 (64-in-1 No Repeat multicart), a port of MesenCE's Bmc64in1NoRepeat: registers at
	$5000-$5003 (and $8000+ for the last) selecting PRG mode, banks, CHR bank and mirroring.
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
	const Regs: { number } = table.create(4, 0)
	Regs[0] = 0

	const function UpdateState()
		const Reg0 = Regs[0]
		const Reg1 = Regs[1]
		const Bank16 = Reg1 % 0x20 * 2 + Reg1 // 0x40 % 0x2

		if bit32.btest(Reg0, 0x80) then
			if bit32.btest(Reg1, 0x80) then
				Cart.SelectPrgPage2x(0, Reg1 % 0x20 * 2)
			else
				Cart.SelectPrgPage(0, Bank16)
				Cart.SelectPrgPage(1, Bank16)
			end
		else
			Cart.SelectPrgPage(1, Bank16)
		end
		Cart.SetMirroringType(if bit32.btest(Reg0, 0x20) then Cartridge.Horizontal else Cartridge.Vertical)
		Cart.SelectChrPage(0, Regs[2] * 4 + Reg0 // 2 % 0x4)
	end

	const function Init()
		Cart.AddRegisterRange(0x5000, 0x5003, Cartridge.RegisterWrite)
	end

	const function Reset(_SoftReset: boolean)
		Regs[0] = 0x80
		Regs[1] = 0x43
		Regs[2] = 0
		Regs[3] = 0

		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			Regs[Address % 0x4] = Value
		else
			Regs[3] = Value
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 3 do
			Write(Regs[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 3 do
			Regs[Index] = Read()
		end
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
