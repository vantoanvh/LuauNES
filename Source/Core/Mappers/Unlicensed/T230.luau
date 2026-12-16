--!optimize 2
--!native

--[[
	UNL-T-230 (mapper 529), a port of MesenCE's T230: VRC2/VRC4-like PRG (16 KB pairs written as one
	register), CHR registers (or a CHR RAM outer PRG bank), mirroring and the VRC IRQ.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrcIrq = require("@Core/Mappers/Konami/VrcIrq")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const HiChrRegs: { number } = table.create(8, 0)
	const LoChrRegs: { number } = table.create(8, 0)
	const Irq = NewVrcIrq(Cart)

	HiChrRegs[0] = 0
	LoChrRegs[0] = 0

	local PrgReg0 = 0
	local PrgReg1 = 0
	local PrgMode = 0
	local OuterBank = 0

	const function UpdateState()
		if Cart.ChrRamSize > 0 then
			Cart.SelectChrPage8x(0, 0)
		else
			for Index = 0, 7 do
				Cart.SelectChrPage(Index, LoChrRegs[Index] + HiChrRegs[Index] * 0x10)
			end
		end

		-- -2 & 0x1F
		if PrgMode == 0 then
			Cart.SelectPrgPage(0, bit32.bor(PrgReg0, OuterBank))
			Cart.SelectPrgPage(2, bit32.bor(0x1E, OuterBank))
		else
			Cart.SelectPrgPage(0, bit32.bor(0x1E, OuterBank))
			Cart.SelectPrgPage(2, bit32.bor(PrgReg0, OuterBank))
		end

		Cart.SelectPrgPage(1, PrgReg1)
		Cart.SelectPrgPage(3, -1)
	end

	const function Init()
		PrgMode = Cart.GetPowerOnByte() % 0x2
		PrgReg0 = Cart.GetPowerOnByte() % 0x20
		PrgReg1 = Cart.GetPowerOnByte() % 0x20

		for Index = 0, 7 do
			LoChrRegs[Index] = Cart.GetPowerOnByte() % 0x10
			HiChrRegs[Index] = Cart.GetPowerOnByte() % 0x20
		end

		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000) + (if bit32.btest(Address, 0x2A) then 0x02 else 0) + (if bit32.btest(Address, 0x15) then 0x01 else 0)

		if Register >= 0x9000 and Register <= 0x9001 then
			if Value == 0 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Value == 1 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Value == 2 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			elseif Value == 3 then
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			end
		elseif Register >= 0x9002 and Register <= 0x9003 then
			PrgMode = bit32.rshift(Value, 1) % 0x2
		elseif Register >= 0xA000 and Register <= 0xA003 then
			PrgReg0 = Value % 0x20 * 2
			PrgReg1 = Value % 0x20 * 2 + 1
		elseif Register >= 0xB000 and Register <= 0xE003 then
			if Cart.ChrRamSize > 0 then
				OuterBank = bit32.band(Value, 0x08) * 4
			else
				const RegNumber = (bit32.rshift(Register, 12) % 0x8 - 3) * 2 + bit32.rshift(Register, 1) % 0x2

				if Register % 0x2 == 0 then
					-- This register holds the low 4 bits
					LoChrRegs[RegNumber] = Value % 0x10
				else
					-- This register holds the high 5 bits
					HiChrRegs[RegNumber] = Value % 0x20
				end
			end
		elseif Register == 0xF000 then
			Irq.SetReloadValueNibble(Value, false)
		elseif Register == 0xF001 then
			Irq.SetReloadValueNibble(Value, true)
		elseif Register == 0xF002 then
			Irq.SetControlValue(Value)
		elseif Register == 0xF003 then
			Irq.AcknowledgeIrq()
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(LoChrRegs[Index])
		end

		for Index = 0, 7 do
			Write(HiChrRegs[Index])
		end

		Irq.Serialize(Write)
		Write(PrgReg0)
		Write(PrgReg1)
		Write(PrgMode)
		Write(OuterBank)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			LoChrRegs[Index] = Read()
		end

		for Index = 0, 7 do
			HiChrRegs[Index] = Read()
		end

		Irq.Deserialize(Read)
		PrgReg0 = Read()
		PrgReg1 = Read()
		PrgMode = Read()
		OuterBank = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		CpuClock = Irq.ProcessCpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
