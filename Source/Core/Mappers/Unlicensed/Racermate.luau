--!optimize 2
--!native

--[[
	Mapper 168 (Racermate), a port of MesenCE's Racermate: 16 KB PRG bank at $8000 (fixed last bank at
	$C000), 64 KB CHR RAM with a switchable upper 4 KB bank, and a 1024-cycle repeating IRQ.

	Design Notes
		The battery is the CHR battery only: the last SaveChrRamSize bytes of the CHR RAM, else its upper
		half. MesenCE's SaveBattery loads the save RAM file instead of saving it, so the save RAM is lost.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x1000,
		ChrRamSize = 0x10000,
		SaveRamSize = 0,
		ForceChrBattery = not Info.IsNes20,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0

	const SaveChrRamSize = math.max(Cart.Info.SaveChrRamSize, 0)
	const ChrBatterySize = if SaveChrRamSize > 0 then SaveChrRamSize else Cart.ChrRamSize // 2
	const BatteryRegions: { Cartridge.BatteryRegion } = if Cart.HasChrBattery then { { Source = Cart.Memory, Base = Cart.ChrRamBase + Cart.ChrRamSize - ChrBatterySize, Size = ChrBatterySize } } else {}

	const function Init()
		IrqCounter = 0

		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
	end

	const function CpuClock()
		IrqCounter = (IrqCounter - 1) % 0x10000

		if IrqCounter == 0 then
			IrqCounter = 1024
			Cart.SetIrqSource(ExternalIrq)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xC000)

		if Register == 0x8000 then
			Cart.SelectPrgPage(0, bit32.rshift(Value, 6) % 0x4)
			Cart.SelectChrPage(1, Value % 0x10)
		elseif Register == 0xC000 then
			IrqCounter = 1024
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
