--!optimize 2
--!native

--[[
	VRC7 expansion audio, a port of MesenCE's Vrc7Audio: the OPLL (Emu2413) sampled at 49716 Hz from the CPU
	clock, the sample change reported as a level change at the CPU cycle of the sample.

	Owned State
		NextTick: the CPU cycle of the next OPLL sample. MesenCE counts a double down from CPU clock rate / 49716
		by 1 per cycle and samples when it reaches 0 (restarting at the full value), so samples come every
		ceil(CPU clock rate / 49716) cycles, the first at cycle ceil - 1. Clocking is lazy: CatchUp runs the
		samples due before a register write or an audio block end.
]]

const Cartridge = require("@Core/Cartridge")
const NewEmu2413 = require("./Emu2413")

const Vrc7Channel = 8
const OpllSampleRate = 49716

export type Vrc7Audio = {
	CatchUp: (CpuCycle: number) -> (),
	ShiftCycles: (Delta: number) -> (),
	Reset: () -> (),
	SetMuted: (Muted: boolean) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewVrc7Audio(Cart: Cartridge.Cart): Vrc7Audio
	const Opll = NewEmu2413()
	const Calc = Opll.Calc
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta
	const SamplePeriod = math.ceil(Cart.CpuClockRate / OpllSampleRate)

	local CurrentReg = 0
	local PreviousOutput = 0
	local Muted = false
	-- The CPU is reset (cycle count -1) after the mapper is created and clocks from cycle 0
	local NextTick = SamplePeriod - 1

	const function CatchUp(CpuCycle: number)
		while NextTick <= CpuCycle do
			const Output = Calc()
			-- A level change of 0 (also when muted) logs nothing
			if Output ~= PreviousOutput and not Muted then
				AddExpansionAudioDelta(Vrc7Channel, NextTick, Output - PreviousOutput)
			end
			PreviousOutput = Output
			NextTick += SamplePeriod
		end
	end

	const function Reset()
		Opll.Reset()
	end

	-- CPU accesses happen after the mapper clock of their cycle
	const function SetMuted(NewMuted: boolean)
		CatchUp(Cart.GetCycleCount())
		Muted = NewMuted
	end

	const function WriteRegister(Address: number, Value: number)
		CatchUp(Cart.GetCycleCount())
		-- "Writes to $9010 and $9030 are disregarded while this bit is set."
		if Muted then
			return
		end

		const Register = bit32.band(Address, 0xF030)
		if Register == 0x9010 then
			CurrentReg = Value
		elseif Register == 0x9030 then
			Opll.WriteReg(CurrentReg, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		CatchUp(Cart.GetCycleCount())
		Write(CurrentReg)
		Write(PreviousOutput)
		Write(NextTick)
		Write(if Muted then 1 else 0)
		Opll.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		CurrentReg = Read()
		PreviousOutput = Read()
		NextTick = Read()
		Muted = Read() ~= 0
		Opll.Deserialize(Read)
	end

	const function ShiftCycles(Delta: number)
		NextTick += Delta
	end

	return {
		CatchUp = CatchUp,
		ShiftCycles = ShiftCycles,
		Reset = Reset,
		SetMuted = SetMuted,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewVrc7Audio
