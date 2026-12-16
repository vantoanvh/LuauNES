--!optimize 2
--!native

--[[
	Mapper 50 (SMB2J conversion), a port of MesenCE's Mapper50: a scrambled 8 KB PRG bank at $C000, fixed
	banks elsewhere (PRG ROM at $6000-$7FFF), and a 4096-cycle IRQ.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4020,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqEnabled = false

	const function Init()
		IrqCounter = 0
		IrqEnabled = false

		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0x0F, Cartridge.PrgRom)
		Cart.SelectPrgPage(0, 0x08)
		Cart.SelectPrgPage(1, 0x09)
		Cart.SelectPrgPage(3, 0x0B)
		Cart.SelectChrPage(0, 0)
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter += 1

			if IrqCounter == 0x1000 then
				Cart.SetIrqSource(ExternalIrq)
				IrqEnabled = false
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0x4120)

		if Register == 0x4020 then
			Cart.SelectPrgPage(2, bit32.band(Value, 0x08) + Value % 0x2 * 4 + bit32.rshift(bit32.band(Value, 0x06), 1))
		elseif Register == 0x4120 then
			if bit32.btest(Value, 0x01) then
				IrqEnabled = true
			else
				Cart.ClearIrqSource(ExternalIrq)
				IrqCounter = 0
				IrqEnabled = false
			end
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
