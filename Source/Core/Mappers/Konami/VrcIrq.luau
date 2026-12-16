--!optimize 2
--!native

--[[
	Konami VRC IRQ counter (VRC4/VRC6/VRC7), a port of MesenCE's VrcIrq: an 8-bit up counter clocked
	every CPU cycle (cycle mode) or every scanline through a prescaler (-3 per CPU cycle, +341 per clock),
	reloading and raising the external IRQ when it overflows.
]]

const Cartridge = require("@Core/Cartridge")

const ExternalIrq = 1

export type VrcIrq = {
	Reset: () -> (),
	ProcessCpuClock: () -> (),
	SetReloadValue: (Value: number) -> (),
	SetReloadValueNibble: (Value: number, HighBits: boolean) -> (),
	SetControlValue: (Value: number) -> (),
	AcknowledgeIrq: () -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function New(Cart: Cartridge.Cart): VrcIrq
	const SetIrqSource = Cart.SetIrqSource

	local ReloadValue = 0
	local Counter = 0
	local PrescalerCounter = 0
	local Enabled = false
	local EnabledAfterAck = false
	local CycleMode = false

	const function Reset()
		PrescalerCounter = 0
		ReloadValue = 0
		Counter = 0
		Enabled = false
		EnabledAfterAck = false
		CycleMode = false
	end

	-- The prescaler is an int16: it wraps (cycle mode adds 338 per cycle)
	const function ProcessCpuClock()
		if Enabled then
			PrescalerCounter = (PrescalerCounter + 0x7FFD) % 0x10000 - 0x8000

			if CycleMode or PrescalerCounter <= 0 then
				if Counter == 0xFF then
					Counter = ReloadValue
					SetIrqSource(ExternalIrq)
				else
					Counter += 1
				end
				PrescalerCounter = (PrescalerCounter + 0x8155) % 0x10000 - 0x8000
			end
		end
	end

	const function SetReloadValue(Value: number)
		ReloadValue = Value
	end

	const function SetReloadValueNibble(Value: number, HighBits: boolean)
		if HighBits then
			ReloadValue = ReloadValue % 0x10 + Value % 0x10 * 0x10
		else
			ReloadValue = bit32.band(ReloadValue, 0xF0) + Value % 0x10
		end
	end

	const function SetControlValue(Value: number)
		EnabledAfterAck = bit32.btest(Value, 0x01)
		Enabled = bit32.btest(Value, 0x02)
		CycleMode = bit32.btest(Value, 0x04)

		if Enabled then
			Counter = ReloadValue
			PrescalerCounter = 341
		end

		Cart.ClearIrqSource(ExternalIrq)
	end

	const function AcknowledgeIrq()
		Enabled = EnabledAfterAck
		Cart.ClearIrqSource(ExternalIrq)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(ReloadValue)
		Write(Counter)
		Write(PrescalerCounter)
		Write(if Enabled then 1 else 0)
		Write(if EnabledAfterAck then 1 else 0)
		Write(if CycleMode then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		ReloadValue = Read()
		Counter = Read()
		PrescalerCounter = Read()
		Enabled = Read() ~= 0
		EnabledAfterAck = Read() ~= 0
		CycleMode = Read() ~= 0
	end

	return {
		Reset = Reset,
		ProcessCpuClock = ProcessCpuClock,
		SetReloadValue = SetReloadValue,
		SetReloadValueNibble = SetReloadValueNibble,
		SetControlValue = SetControlValue,
		AcknowledgeIrq = AcknowledgeIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return New
