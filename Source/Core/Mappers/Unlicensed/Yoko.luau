--!optimize 2
--!native

--[[
	UNL-YOKO (mapper 264), a port of MesenCE's Yoko: 8 KB PRG registers (or 16 KB/32 KB outer bank modes),
	2 KB CHR registers, mirroring, a 16-bit down-counting CPU cycle IRQ, DIP switches at $5000-$53FF and
	four scratch registers at $5400-$5FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x800,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
		AllowRegisterRead = true,
		DipSwitchCount = 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(7, 0)
	const ExRegs: { number } = table.create(4, 0)

	Regs[0] = 0
	ExRegs[0] = 0

	local Mode = 0
	local Bank = 0
	local IrqCounter = 0
	local IrqEnabled = false

	const function UpdateState()
		Cart.SetMirroringType(if bit32.btest(Mode, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)

		Cart.SelectChrPage(0, Regs[3])
		Cart.SelectChrPage(1, Regs[4])
		Cart.SelectChrPage(2, Regs[5])
		Cart.SelectChrPage(3, Regs[6])

		if bit32.btest(Mode, 0x10) then
			const Outer = bit32.band(Bank, 0x08) * 2

			Cart.SelectPrgPage(0, Outer + Regs[0] % 0x10)
			Cart.SelectPrgPage(1, Outer + Regs[1] % 0x10)
			Cart.SelectPrgPage(2, Outer + Regs[2] % 0x10)
			Cart.SelectPrgPage(3, Outer + 0x0F)
		elseif bit32.btest(Mode, 0x08) then
			Cart.SelectPrgPage4x(0, bit32.band(Bank, 0xFE) * 2)
		else
			Cart.SelectPrgPage2x(0, Bank * 2)
			Cart.SelectPrgPage2x(1, -2)
		end
	end

	const function Init()
		for Index = 0, 6 do
			Regs[Index] = 0
		end

		for Index = 0, 3 do
			ExRegs[Index] = 0
		end

		Mode = 0
		Bank = 0
		IrqCounter = 0
		IrqEnabled = false

		Cart.RemoveRegisterRange(0x5000, 0x53FF, Cartridge.RegisterWrite)
		Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)

		UpdateState()
	end

	const function Reset(SoftReset: boolean)
		if SoftReset then
			Mode = 0
			Bank = 0
		end
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter - 1) % 0x10000

			if IrqCounter == 0 then
				IrqEnabled = false
				IrqCounter = 0xFFFF
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function ReadRegister(Address: number): number
		if Address <= 0x53FF then
			return bit32.band(Cart.GetOpenBus(), 0xFC) + Cart.GetDipSwitches()
		end

		return ExRegs[Address % 0x4]
	end

	-- Register reads are below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			ExRegs[Address % 0x4] = Value
			return
		end

		const Register = bit32.band(Address, 0x8C17)

		if Register == 0x8000 then
			Bank = Value
			UpdateState()
		elseif Register == 0x8400 then
			Mode = Value
			UpdateState()
		elseif Register == 0x8800 then
			IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0x8801 then
			IrqEnabled = bit32.btest(Mode, 0x80)
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
		elseif Register == 0x8C00 then
			Regs[0] = Value
			UpdateState()
		elseif Register == 0x8C01 then
			Regs[1] = Value
			UpdateState()
		elseif Register == 0x8C02 then
			Regs[2] = Value
			UpdateState()
		elseif Register == 0x8C10 then
			Regs[3] = Value
			UpdateState()
		elseif Register == 0x8C11 then
			Regs[4] = Value
			UpdateState()
		elseif Register == 0x8C16 then
			Regs[5] = Value
			UpdateState()
		elseif Register == 0x8C17 then
			Regs[6] = Value
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 6 do
			Write(Regs[Index])
		end

		for Index = 0, 3 do
			Write(ExRegs[Index])
		end

		Write(Mode)
		Write(Bank)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 6 do
			Regs[Index] = Read()
		end

		for Index = 0, 3 do
			ExRegs[Index] = Read()
		end

		Mode = Read()
		Bank = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		CpuClock = CpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
