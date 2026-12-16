--!optimize 2
--!native

--[[
	Mapper 42 (FDS conversions), a port of MesenCE's Mapper42: fixed last 32 KB PRG at $8000, a switchable
	8 KB PRG ROM bank at $6000-$7FFF, and a CPU cycle IRQ counter (asserted while it is at $6000-$7FFF).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqEnabled = false
	local PrgReg = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgReg % 0x10, Cartridge.PrgRom)
	end

	const function Init()
		IrqCounter = 0
		IrqEnabled = false
		PrgReg = 0

		Cart.SelectPrgPage(0, -4)
		Cart.SelectPrgPage(1, -3)
		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)
		Cart.SelectChrPage(0, 0)

		UpdateState()
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter += 1

			if IrqCounter >= 0x8000 then
				IrqCounter -= 0x8000
			end

			if IrqCounter >= 0x6000 then
				Cart.SetIrqSource(ExternalIrq)
			else
				Cart.ClearIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE003)

		if Register == 0x8000 then
			if Cart.ChrRomSize > 0 then
				Cart.SelectChrPage(0, Value % 0x10)
			end
		elseif Register == 0xE000 then
			PrgReg = Value % 0x10
			UpdateState()
		elseif Register == 0xE001 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0xE002 then
			IrqEnabled = Value == 0x02

			if not IrqEnabled then
				Cart.ClearIrqSource(ExternalIrq)
				IrqCounter = 0
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(PrgReg)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		PrgReg = Read()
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
