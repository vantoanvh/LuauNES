--!optimize 2
--!native

--[[
	The Yamaha YMF288 (OPN3-L) as ymfm models it at medium fidelity: a port of ymfm::ymf288 with one output
	sample per 144 OPN clocks, made of the FM engine, the ADPCM-A rhythm channels and the SSG. Only the
	write path is ported (the EPSM maps no reads), so the status registers and the busy flag do not exist.

	Owned State
		Address: the address register (bit 8 selects the upper register bank).
		IrqEnable/FlagControl: the extra IRQ registers (0x29 and 0x110) that mask the timer flags.
]]

const NewFmEngine = require("./FmEngine")
const NewAdpcmA = require("./AdpcmA")
const NewSsg = require("./Ssg")

export type Environment = {
	-- The 8 KB ADPCM-A sample ROM
	AdpcmRom: buffer,
	-- Starts timer 0 (A) or 1 (B) for Duration OPN clocks; 0 cancels it
	SetTimer: (Timer: number, Duration: number) -> (),
	UpdateIrq: (Asserted: boolean) -> (),
}

export type Ymf288 = {
	Write: (Offset: number, Value: number) -> (),
	-- One sample: the FM and ADPCM sums for the left and right output, and the SSG sum for both
	Generate: () -> (number, number, number),
	TimerExpired: (Timer: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewYmf288(Env: Environment): Ymf288
	const Fm = NewFmEngine({ SetTimer = Env.SetTimer, UpdateIrq = Env.UpdateIrq })
	const Ssg = NewSsg()
	const AdpcmA = NewAdpcmA(Env.AdpcmRom)

	local Address = 0
	local IrqEnable = 0x03
	local FlagControl = 0x03

	const function UpdateIrqMask()
		Fm.SetIrqMask(bit32.band(IrqEnable, bit32.bnot(FlagControl), 0x03))
	end

	const function WriteData(Value: number)
		-- Ignored when paired with an upper address
		if Address >= 0x100 then
			return
		end

		if Address < 0x0E then
			Ssg.Write(Address, Value)
		elseif Address < 0x10 then
			-- The I/O ports are not supported
			return
		elseif Address < 0x20 then
			AdpcmA.Write(Address % 16, Value)
		elseif Address == 0x27 then
			-- The mode register: CSM is not supported, so its bit is masked
			Fm.Write(Address, Value % 128)
		elseif Address == 0x29 then
			IrqEnable = Value
			UpdateIrqMask()
		else
			Fm.Write(Address, Value)
		end
	end

	const function WriteDataHigh(Value: number)
		-- Ignored when paired with a lower address
		if Address < 0x100 then
			return
		end

		if Address == 0x110 then
			-- The IRQ flag control: bit 7 resets the flags, otherwise the rest masks them
			if Value >= 128 then
				Fm.SetResetStatus(0, 0xFF)
			else
				FlagControl = Value
				UpdateIrqMask()
			end
		else
			Fm.Write(Address, Value)
		end
	end

	-- ymf288::write
	const function Write(Offset: number, Value: number)
		const Port = Offset % 4
		if Port == 0 then
			Address = Value
		elseif Port == 1 then
			WriteData(Value)
		elseif Port == 2 then
			Address = 0x100 + Value
		else
			WriteDataHigh(Value)
		end
	end

	-- ymf288::reset
	const function Reset()
		Fm.Reset()
		Ssg.Reset()
		AdpcmA.Reset()

		-- The special interrupt states, then the upper status read that propagates the IRQs
		IrqEnable = 0x03
		FlagControl = 0x00
		Fm.SetResetStatus(0, 0xFF)
	end

	-- ymf288::generate and clock_fm_and_adpcm for one sample
	const function Generate(): (number, number, number)
		-- The envelope counter clocks the ADPCM-A on every envelope cycle (channels 4 and 5 every other one)
		const EnvelopeCounter = Fm.Clock()
		if EnvelopeCounter % 4 == 0 then
			AdpcmA.Clock(if EnvelopeCounter // 4 % 2 == 1 then 0x0F else 0x3F)
		end

		-- Bit 7 of the IRQ enable register selects 6-channel over 3-channel mode
		const Left, Right = Fm.Output(IrqEnable >= 128)
		const OutputLeft, OutputRight = AdpcmA.Output(Left, Right)
		return OutputLeft, OutputRight, Ssg.Generate()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Address)
		Write(IrqEnable)
		Write(FlagControl)
		Fm.Serialize(Write)
		Ssg.Serialize(Write)
		AdpcmA.Serialize(Write)
	end

	const function Deserialize(Read: () -> number)
		Address = Read()
		IrqEnable = Read()
		FlagControl = Read()
		Fm.Deserialize(Read)
		Ssg.Deserialize(Read)
		AdpcmA.Deserialize(Read)
	end

	Reset()

	return {
		Write = Write,
		Generate = Generate,
		TimerExpired = Fm.TimerExpired,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewYmf288
