--!optimize 2

--[[
	Mapper 40 (NTDEC 2722, SMB2J pirate), a port of MesenCE's Mapper40: fixed 8 KB PRG banks around a
	switchable $C000 bank, PRG bank 6 at $6000, and an IRQ 4096 CPU cycles after $A000 is written.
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

	const function CpuClock()
		if IrqCounter > 0 then
			IrqCounter -= 1
			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE000)
		if Register == 0x8000 then
			IrqCounter = 0
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xA000 then
			IrqCounter = 4096
		elseif Register == 0xE000 then
			Cart.SelectPrgPage(2, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
	end

	-- InitMapper
	IrqCounter = 0
	Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 6, Cartridge.PrgRom)
	Cart.SelectPrgPage(0, 4)
	Cart.SelectPrgPage(1, 5)
	Cart.SelectPrgPage(3, 7)
	Cart.SelectChrPage(0, 0)

	return {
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
