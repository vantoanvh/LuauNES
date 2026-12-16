--!optimize 2
--!native

--[[
	Mapper 83 (Cony/Yoko), a port of MesenCE's Mapper83: 8 KB PRG and 1 KB/2 KB CHR registers or a 32 KB
	PRG outer bank mode, mirroring control, a 16-bit down-counting CPU cycle IRQ, DIP switches at $5000
	and four scratch registers at $5100-$5103.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		AllowRegisterRead = true,
		DipSwitchCount = 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(11, 0)
	const ExRegs: { number } = table.create(4, 0)

	Regs[0] = 0
	ExRegs[0] = 0

	local Is2kBank = false
	local IsNot2kBank = false
	local Mode = 0
	local Bank = 0
	local IrqCounter = 0
	local IrqEnabled = false

	const function UpdateState()
		const Mirroring = Mode % 0x4

		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.Vertical)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		end

		if Is2kBank and not IsNot2kBank then
			Cart.SelectChrPage2x(0, Regs[0] * 2)
			Cart.SelectChrPage2x(1, Regs[1] * 2)
			Cart.SelectChrPage2x(2, Regs[6] * 2)
			Cart.SelectChrPage2x(3, Regs[7] * 2)
		else
			const OuterChr = bit32.band(Bank, 0x30) * 16

			for Index = 0, 7 do
				Cart.SelectChrPage(Index, bit32.bor(Regs[Index], OuterChr))
			end
		end

		if bit32.btest(Mode, 0x40) then
			Cart.SelectPrgPage2x(0, Bank % 0x40 * 2)
			Cart.SelectPrgPage2x(1, bit32.bor(bit32.band(Bank, 0x30), 0x0F) * 2)
		else
			Cart.SelectPrgPage(0, Regs[8])
			Cart.SelectPrgPage(1, Regs[9])
			Cart.SelectPrgPage(2, Regs[10])
			Cart.SelectPrgPage(3, -1)
		end
	end

	const function Init()
		for Index = 0, 10 do
			Regs[Index] = 0
		end

		for Index = 0, 3 do
			ExRegs[Index] = 0
		end

		Is2kBank = false
		IsNot2kBank = false
		Mode = 0
		Bank = 0
		IrqCounter = 0
		IrqEnabled = false

		Cart.AddRegisterRange(0x5000, 0x5000, Cartridge.RegisterRead)
		Cart.AddRegisterRange(0x5100, 0x5103, Cartridge.RegisterAny)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)

		UpdateState()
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
		if Address == 0x5000 then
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
		elseif Address >= 0x8300 and Address <= 0x8302 then
			Mode = bit32.band(Mode, 0xBF)
			Regs[Address - 0x8300 + 8] = Value
			UpdateState()
		elseif Address >= 0x8310 and Address <= 0x8317 then
			Regs[Address - 0x8310] = Value

			if Address >= 0x8312 and Address <= 0x8315 then
				IsNot2kBank = true
			end

			UpdateState()
		elseif Address == 0x8000 then
			Is2kBank = true
			Bank = Value
			Mode = bit32.bor(Mode, 0x40)
			UpdateState()
		elseif Address == 0xB000 or Address == 0xB0FF or Address == 0xB1FF then
			-- Dragon Ball Z Party [p1] BMC
			Bank = Value
			Mode = bit32.bor(Mode, 0x40)
			UpdateState()
		elseif Address == 0x8100 then
			Mode = bit32.bor(Value, bit32.band(Mode, 0x40))
			UpdateState()
		elseif Address == 0x8200 then
			IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0x8201 then
			IrqEnabled = bit32.btest(Mode, 0x80)
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 10 do
			Write(Regs[Index])
		end

		for Index = 0, 3 do
			Write(ExRegs[Index])
		end

		Write(if Is2kBank then 1 else 0)
		Write(if IsNot2kBank then 1 else 0)
		Write(Mode)
		Write(Bank)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 10 do
			Regs[Index] = Read()
		end

		for Index = 0, 3 do
			ExRegs[Index] = Read()
		end

		Is2kBank = Read() ~= 0
		IsNot2kBank = Read() ~= 0
		Mode = Read()
		Bank = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	return {
		Init = Init,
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
