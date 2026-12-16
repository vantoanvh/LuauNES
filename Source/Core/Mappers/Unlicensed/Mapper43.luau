--!optimize 2
--!native

--[[
	Mapper 43 (SMB2J conversion), a port of MesenCE's Mapper43: PRG ROM mapped at $5000-$7FFF and
	$8000-$FFFF with a scrambled bank register at $4022, a bank swap at $4120, and a 4096-cycle IRQ.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1
-- MesenCE's lut[8] for the $4022 bank register
const BankLut = { 4, 3, 5, 3, 6, 3, 7, 3 }

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4020,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Reg = 0
	local Swap = false
	local IrqCounter = 0
	local IrqEnabled = false

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, if Swap then 0 else 2, Cartridge.PrgRom)
		Cart.SelectPrgPage(2, Reg)
		Cart.SelectPrgPage(3, if Swap then 8 else 9)
	end

	const function Init()
		IrqCounter = 0
		IrqEnabled = false
		Swap = false
		Reg = 0

		UpdateState()
		Cart.SetCpuMemoryMapping(0x5000, 0x5FFF, 8, Cartridge.PrgRom)
		Cart.SelectPrgPage(0, 1)
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter += 1

			if IrqCounter >= 4096 then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF1FF)

		if Register == 0x4022 then
			Reg = BankLut[Value % 0x8 + 1]
			UpdateState()
		elseif Register == 0x4120 then
			Swap = bit32.btest(Value, 0x01)
			UpdateState()
		elseif Register == 0x8122 or Register == 0x4122 then
			IrqEnabled = bit32.btest(Value, 0x01)
			Cart.ClearIrqSource(ExternalIrq)
			IrqCounter = 0
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(Reg)
		Write(if Swap then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		Reg = Read()
		Swap = Read() ~= 0
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
