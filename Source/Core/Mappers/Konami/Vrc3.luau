--!optimize 2
--!native

--[[
	Mapper 73 (VRC3), a port of MesenCE's VRC3: 16 KB switchable PRG at $8000 and a 16-bit (or 8-bit)
	CPU-cycle up counter IRQ.

	Design Notes
		MesenCE's 8-bit mode tests the mode flag instead of the counter for overflow, so it never reloads
		or raises the IRQ; reproduced.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqEnableOnAck = false
	local IrqEnabled = false
	local SmallCounter = false
	local IrqReload = 0
	local IrqCounter = 0

	const function Init()
		Cart.SelectPrgPage(1, -1)
		Cart.SelectChrPage(0, 0)
	end

	const function CpuClock()
		if IrqEnabled then
			if SmallCounter then
				IrqCounter = bit32.band(IrqCounter, 0xFF00) + (IrqCounter + 1) % 0x100
			else
				IrqCounter = (IrqCounter + 1) % 0x10000
				if IrqCounter == 0 then
					IrqCounter = IrqReload
					Cart.SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		const Nibble = Value % 0x10
		if Register == 0x8000 then
			IrqReload = bit32.band(IrqReload, 0xFFF0) + Nibble
		elseif Register == 0x9000 then
			IrqReload = bit32.band(IrqReload, 0xFF0F) + Nibble * 0x10
		elseif Register == 0xA000 then
			IrqReload = bit32.band(IrqReload, 0xF0FF) + Nibble * 0x100
		elseif Register == 0xB000 then
			IrqReload = bit32.band(IrqReload, 0x0FFF) + Nibble * 0x1000
		elseif Register == 0xC000 then
			IrqEnabled = bit32.btest(Value, 0x02)
			if IrqEnabled then
				IrqCounter = IrqReload
			end
			SmallCounter = bit32.btest(Value, 0x04)
			IrqEnableOnAck = bit32.btest(Value, 0x01)
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xD000 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqEnabled = IrqEnableOnAck
		elseif Register == 0xF000 then
			Cart.SelectPrgPage(0, Value % 0x8)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if IrqEnableOnAck then 1 else 0)
		Write(if SmallCounter then 1 else 0)
		Write(if IrqEnabled then 1 else 0)
		Write(IrqCounter)
		Write(IrqReload)
	end

	const function Deserialize(Read: () -> number)
		IrqEnableOnAck = Read() ~= 0
		SmallCounter = Read() ~= 0
		IrqEnabled = Read() ~= 0
		IrqCounter = Read()
		IrqReload = Read()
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
