--!optimize 2
--!native

--[[
	Mapper 65 (Irem H-3001), a port of MesenCE's IremH3001: three switchable 8 KB PRG banks, eight 1 KB
	CHR banks, mirroring and a 16-bit CPU-cycle down counter IRQ.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqEnabled = false
	local IrqCounter = 0
	local IrqReloadValue = 0

	const function Init()
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 1)
		Cart.SelectPrgPage(2, 0xFE)
		Cart.SelectPrgPage(3, -1)
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter - 1) % 0x10000
			if IrqCounter == 0 then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	-- Registers decode the full address
	const function WriteRegister(Address: number, Value: number)
		if Address == 0x8000 then
			Cart.SelectPrgPage(0, Value)
		elseif Address == 0x9001 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x80) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Address == 0x9003 then
			IrqEnabled = bit32.btest(Value, 0x80)
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0x9004 then
			IrqCounter = IrqReloadValue
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0x9005 then
			IrqReloadValue = IrqReloadValue % 0x100 + Value * 0x100
		elseif Address == 0x9006 then
			IrqReloadValue = bit32.band(IrqReloadValue, 0xFF00) + Value
		elseif Address == 0xA000 then
			Cart.SelectPrgPage(1, Value)
		elseif Address >= 0xB000 and Address <= 0xB007 then
			Cart.SelectChrPage(Address - 0xB000, Value)
		elseif Address == 0xC000 then
			Cart.SelectPrgPage(2, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if IrqEnabled then 1 else 0)
		Write(IrqCounter)
		Write(IrqReloadValue)
	end

	const function Deserialize(Read: () -> number)
		IrqEnabled = Read() ~= 0
		IrqCounter = Read()
		IrqReloadValue = Read()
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
