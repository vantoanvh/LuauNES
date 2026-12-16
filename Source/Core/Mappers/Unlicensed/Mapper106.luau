--!optimize 2
--!native

--[[
	Mapper 106 (Super Mario Bros. 3 bootleg), a port of MesenCE's Mapper106: eight 1 KB CHR banks, four
	8 KB PRG banks and a 16-bit CPU-cycle IRQ counter counting up to overflow.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqEnabled = false

	const function Init()
		IrqEnabled = false
		IrqCounter = 0

		Cart.SelectPrgPage(0, -1)
		Cart.SelectPrgPage(1, -1)
		Cart.SelectPrgPage(2, -1)
		Cart.SelectPrgPage(3, -1)
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter + 1) % 0x10000
			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
				IrqEnabled = false
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x10
		if Register == 0 or Register == 2 then
			Cart.SelectChrPage(Register, bit32.band(Value, 0xFE))
		elseif Register == 1 or Register == 3 then
			Cart.SelectChrPage(Register, bit32.bor(Value, 0x01))
		elseif Register <= 7 then
			Cart.SelectChrPage(Register, Value)
		elseif Register == 8 or Register == 0x0B then
			Cart.SelectPrgPage(Register - 8, Value % 0x10 + 0x10)
		elseif Register == 9 or Register == 0x0A then
			Cart.SelectPrgPage(Register - 8, Value % 0x20)
		elseif Register == 0x0D then
			IrqEnabled = false
			IrqCounter = 0
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0x0E then
			IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
		elseif Register == 0x0F then
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
			IrqEnabled = true
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
