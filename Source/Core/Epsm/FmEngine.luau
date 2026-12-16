--!optimize 2
--!native

--[[
	FM core of the Yamaha YMF288: six channels of four operators with the OPNA register set, a port of ymfm's
	fm_engine_base, opn_registers_base<true>, fm_operator and fm_channel. Only what the YMF288 reaches is
	ported: no CSM (the YMF288 masks the mode register's bit 7) and no 2-operator channels.

	Owned State
		Reg: the 0x200 register bytes (0xB8-0xBF and 0x1B8-0x1BF are the latches of the 0xA0 frequency pairs).
		Operators are indexed 1-24 as channel * 4 + slot, slot being ymfm's position in its channel's operator
		list; their register offsets follow ymfm's operator_offset of the operator numbers in OperatorNumbers.
		The parameters derived from the registers (phase step, rates, levels ...) are cached by Prepare, which
		runs on the first clock after any register write like ymfm's prepare, so reading them is the same as
		reading the registers.

	Design Notes
		Phases and counters that ymfm keeps in uint32 only wrap where it matters (the phase), the others are only
		read through bits that a wrap cannot change. Attenuation and the envelope counter arithmetic keeps the
		unsigned wrap of ymfm's attack formula.
		The timers are the interface's: the engine only asks for a duration and reports expiry through
		TimerExpired.
]]

const Tables = require("./FmTables")

const Attack = 1
const Decay = 2
const Sustain = 3
const Release = 4

const ChannelCount = 6
const OperatorCount = 24
-- A quiet operator: its envelope attenuation is above this
const EgQuiet = 0x380
const RegisterCount = 0x200
-- OPERATORS * the fixed prescale of 6: OPN clocks per FM sample
const SampleClocks = 144
const StatusTimerA = 0x01
const StatusTimerB = 0x02
const StatusBusy = 0x80
const TwoPow32 = 4294967296

-- opn_registers_base<true>::channel_offset by channel
const ChannelOffsets = { 0, 1, 2, 0x100, 0x101, 0x102 }

-- operator_map: the operator numbers of each channel's four slots, flattened by channel * 4 + slot
const OperatorNumbers = { 0, 6, 3, 9, 1, 7, 4, 10, 2, 8, 5, 11, 12, 18, 15, 21, 13, 19, 16, 22, 14, 20, 17, 23 }

-- s_algorithm_ops by algorithm: the input of operator 2 (0 or 1), 3 and 4 as an opout index, and whether
-- operators 1, 2, 3 join the output
const AlgorithmOp2In = { 1, 0, 0, 1, 1, 1, 1, 0 }
const AlgorithmOp3In = { 2, 5, 2, 0, 0, 1, 0, 0 }
const AlgorithmOp4In = { 3, 3, 6, 7, 3, 1, 0, 0 }
const AlgorithmOut1 = { false, false, false, false, false, false, false, true }
const AlgorithmOut2 = { false, false, false, false, true, true, true, true }
const AlgorithmOut3 = { false, false, false, false, false, true, true, true }

-- lfo_max_count by LFO rate
const LfoMaxCount = { [0] = 109, 78, 72, 68, 63, 45, 9, 6 }

-- Divisor of the LFO AM value by AM sensitivity: 1 << ((1 << (sensitivity ^ 3)) - 1)
const AmDivisors = { [0] = 128, 8, 2, 1 }

export type Environment = {
	-- Starts timer 0 (A) or 1 (B) for Duration OPN clocks; 0 cancels it
	SetTimer: (Timer: number, Duration: number) -> (),
	UpdateIrq: (Asserted: boolean) -> (),
}

export type FmEngine = {
	Reset: () -> (),
	Write: (RegisterNumber: number, Value: number) -> (),
	-- One FM sample step; returns the envelope counter, which clocks the ADPCM-A
	Clock: () -> number,
	-- The summed channel outputs (left, right) of the first 3 or all 6 channels
	Output: (AllChannels: boolean) -> (number, number),
	TimerExpired: (Timer: number) -> (),
	SetResetStatus: (Set: number, Reset: number) -> (),
	SetIrqMask: (Mask: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- 1 << N for N in 0-31
const PowersOfTwo: { number } = table.create(32, 1)
for Exponent = 0, 31 do
	PowersOfTwo[Exponent] = 2 ^ Exponent
end

-- The full sine waveform: absolute attenuation of each of the 1024 phases (abs_sin_attenuation)
const SineAttenuation: { number } = table.create(1024, 0)
for Index = 0, 1023 do
	local Low = Index % 256
	if Index // 256 % 2 == 1 then
		Low = 255 - Low
	end
	SineAttenuation[Index] = Tables.SinQuarter[Low + 1]
end

-- attenuation_to_volume's s_power_table: the implied 0x400 bit incorporated and shifted up by 2
const PowerTable: { number } = table.create(256, 0)
for Index = 0, 255 do
	PowerTable[Index] = (Tables.PowerMantissa[Index + 1] + 0x400) * 4
end

-- attenuation_increment: the 4-bit increment of rate R at stepping index I is IncrementTable[R + 1] // 16 ^ I % 16
const IncrementTable = Tables.IncrementTable
const SixteenPowers: { number } = table.create(8, 1)
for Exponent = 0, 7 do
	SixteenPowers[Exponent] = 16 ^ Exponent
end

const function NewFmEngine(Env: Environment): FmEngine
	const SetTimer = Env.SetTimer
	const UpdateIrq = Env.UpdateIrq

	const Reg: { number } = table.create(RegisterCount, 0)
	Reg[0] = 0

	local EnvCounter = 0
	local Status = 0
	local IrqMask = StatusTimerA + StatusTimerB
	local IrqState = false
	const TimerRunning = { [0] = false, false }
	local TotalClocks = 0
	local Modified = true
	local PrepareCount = 0
	local LfoCounter = 0
	local LfoAm = 0
	-- LFO state of the current prepare
	local LfoEnabled = false
	local LfoRate = 0
	local MultiFreq = false

	-- Operators
	const Phase: { number } = table.create(OperatorCount, 0)
	const Attenuation: { number } = table.create(OperatorCount, 0x3ff)
	const State: { number } = table.create(OperatorCount, Release)
	const SsgInverted: { number } = table.create(OperatorCount, 0)
	const KeyState: { number } = table.create(OperatorCount, 0)
	const KeyOn: { number } = table.create(OperatorCount, 0)
	const OperatorOffset: { number } = table.create(OperatorCount, 0)
	const OperatorChannel: { number } = table.create(OperatorCount, 0)

	-- The operator parameters cached by Prepare; PhaseStep is -1 while the LFO modulates it
	const PhaseStep: { number } = table.create(OperatorCount, 0)
	const TotalLevel: { number } = table.create(OperatorCount, 0)
	const BlockFreq: { number } = table.create(OperatorCount, 0)
	const Detune: { number } = table.create(OperatorCount, 0)
	const Multiple: { number } = table.create(OperatorCount, 0)
	const SustainLevel: { number } = table.create(OperatorCount, 0)
	const SsgEnabled: { boolean } = table.create(OperatorCount, false)
	const SsgMode: { number } = table.create(OperatorCount, 0)
	const AmEnabled: { boolean } = table.create(OperatorCount, false)
	-- Envelope rate of operator O in state S (Attack-Release): Rates[(O - 1) * 4 + S]
	const Rates: { number } = table.create(OperatorCount * 4, 0)

	-- Channels
	const Feedback0: { number } = table.create(ChannelCount, 0)
	const Feedback1: { number } = table.create(ChannelCount, 0)
	const FeedbackIn: { number } = table.create(ChannelCount, 0)
	const Active: { boolean } = table.create(ChannelCount, true)
	-- Cached channel registers
	const FeedbackLevel: { number } = table.create(ChannelCount, 0)
	const Algorithm: { number } = table.create(ChannelCount, 0)
	const OutputLeft: { boolean } = table.create(ChannelCount, false)
	const OutputRight: { boolean } = table.create(ChannelCount, false)
	const AmDivisor: { number } = table.create(ChannelCount, 1)
	const PmSensitivity: { number } = table.create(ChannelCount, 0)

	for Operator = 1, OperatorCount do
		const Number = OperatorNumbers[Operator]
		const InGroup = Number % 12
		OperatorOffset[Operator] = InGroup + InGroup // 3 + 0x100 * (Number // 12)
		OperatorChannel[Operator] = (Operator - 1) // 4 + 1
	end

	-- opn_lfo_pm_phase_adjustment: the signed frequency adjustment for the 7 high bits of the F-number
	const function LfoPmAdjustment(FnumBits: number, Sensitivity: number, RawPm: number): number
		const AbsolutePm = if RawPm < 0 then -RawPm else RawPm
		const Shifts = Tables.LfoPmShifts[Sensitivity * 8 + AbsolutePm % 8 + 1]
		local Adjust = FnumBits // PowersOfTwo[Shifts % 16] + FnumBits // PowersOfTwo[Shifts // 16]
		if Sensitivity > 5 then
			Adjust *= PowersOfTwo[Sensitivity - 5]
		end
		Adjust //= 4
		return if RawPm < 0 then -Adjust else Adjust
	end

	-- compute_phase_step
	const function ComputePhaseStep(Operator: number, RawPm: number): number
		const Freq = BlockFreq[Operator]
		local Fnum = Freq % 2048 * 2
		const Sensitivity = PmSensitivity[OperatorChannel[Operator]]
		if Sensitivity ~= 0 then
			Fnum = (Fnum + LfoPmAdjustment(Freq // 16 % 128, Sensitivity, RawPm)) % 4096
		end
		const Block = Freq // 2048 % 8
		const Step = (Fnum * PowersOfTwo[Block] // 4 + Detune[Operator]) % 0x20000
		return Step * Multiple[Operator] // 2
	end

	-- cache_operator_data
	const function CacheOperator(Operator: number)
		const Channel = OperatorChannel[Operator]
		const ChannelOffset = ChannelOffsets[Channel]
		const Offset = OperatorOffset[Operator]

		local Freq = Reg[0xA4 + ChannelOffset] % 64 * 256 + Reg[0xA0 + ChannelOffset]
		if MultiFreq and ChannelOffset == 2 then
			local Slot = -1
			if Offset == 2 then
				Slot = 1
			elseif Offset == 10 then
				Slot = 2
			elseif Offset == 6 then
				Slot = 0
			end
			if Slot >= 0 then
				Freq = Reg[0xAC + Slot] % 64 * 256 + Reg[0xA8 + Slot]
			end
		end
		BlockFreq[Operator] = Freq

		-- The 5-bit key code: the top 4 bits plus a function of the next lower F-number bits
		const KeyCode = Freq // 1024 % 16 * 2 + 0xFE80 // PowersOfTwo[Freq // 128 % 16] % 2

		const DetuneRegister = Reg[0x30 + Offset] // 16 % 8
		const DetuneValue = Tables.DetuneAdjustment[KeyCode * 4 + DetuneRegister % 4 + 1]
		Detune[Operator] = if DetuneRegister >= 4 then -DetuneValue else DetuneValue

		local MultipleValue = Reg[0x30 + Offset] % 16 * 2
		if MultipleValue == 0 then
			MultipleValue = 1
		end
		Multiple[Operator] = MultipleValue

		if not LfoEnabled or PmSensitivity[Channel] == 0 then
			PhaseStep[Operator] = ComputePhaseStep(Operator, 0)
		else
			PhaseStep[Operator] = -1
		end

		TotalLevel[Operator] = Reg[0x40 + Offset] % 128 * 8

		local Sustain4 = Reg[0x80 + Offset] // 16
		if Sustain4 == 15 then
			Sustain4 = 31
		end
		SustainLevel[Operator] = Sustain4 * 32

		const Ksr = KeyCode // PowersOfTwo[3 - Reg[0x50 + Offset] // 64]
		const Base = (Operator - 1) * 4
		const AttackRate = Reg[0x50 + Offset] % 32 * 2
		const DecayRate = Reg[0x60 + Offset] % 32 * 2
		const SustainRate = Reg[0x70 + Offset] % 32 * 2
		const ReleaseRate = Reg[0x80 + Offset] % 16 * 4 + 2
		-- effective_rate: a raw rate of 0 stays 0, else plus the key scale, at most 63
		Rates[Base + Attack] = if AttackRate == 0 then 0 else math.min(AttackRate + Ksr, 63)
		Rates[Base + Decay] = if DecayRate == 0 then 0 else math.min(DecayRate + Ksr, 63)
		Rates[Base + Sustain] = if SustainRate == 0 then 0 else math.min(SustainRate + Ksr, 63)
		Rates[Base + Release] = math.min(ReleaseRate + Ksr, 63)

		SsgEnabled[Operator] = Reg[0x90 + Offset] // 8 % 2 == 1
		SsgMode[Operator] = Reg[0x90 + Offset] % 8
		AmEnabled[Operator] = Reg[0x60 + Offset] >= 128
	end

	const function StartAttack(Operator: number, IsRestart: boolean)
		if State[Operator] == Attack then
			return
		end
		State[Operator] = Attack

		if not IsRestart then
			-- Inverted at the start only for the inverted SSG-EG modes
			SsgInverted[Operator] = if SsgEnabled[Operator] and SsgMode[Operator] >= 4 then 1 else 0
			Phase[Operator] = 0
		end

		if Rates[(Operator - 1) * 4 + Attack] >= 62 then
			Attenuation[Operator] = 0
		end
	end

	const function StartRelease(Operator: number)
		if State[Operator] >= Release then
			return
		end
		State[Operator] = Release

		-- An inverted attenuation snaps to its inverted value as the starting point
		if SsgInverted[Operator] ~= 0 then
			Attenuation[Operator] = (0x200 - Attenuation[Operator]) % 0x400
			SsgInverted[Operator] = 0
		end
	end

	-- fm_channel::prepare for every channel
	const function Prepare()
		LfoEnabled = Reg[0x22] // 8 % 2 == 1
		LfoRate = Reg[0x22] % 8
		MultiFreq = Reg[0x27] // 64 % 4 ~= 0

		for Channel = 1, ChannelCount do
			const ChannelOffset = ChannelOffsets[Channel]
			const Control = Reg[0xB0 + ChannelOffset]
			const Pan = Reg[0xB4 + ChannelOffset]
			FeedbackLevel[Channel] = Control // 8 % 8
			Algorithm[Channel] = Control % 8
			OutputLeft[Channel] = Pan >= 128
			OutputRight[Channel] = Pan // 64 % 2 == 1
			AmDivisor[Channel] = AmDivisors[Pan // 16 % 4]
			PmSensitivity[Channel] = Pan % 8
		end

		for Channel = 1, ChannelCount do
			local ChannelActive = false
			for Slot = 1, 4 do
				const Operator = (Channel - 1) * 4 + Slot
				CacheOperator(Operator)

				-- clock_keystate
				const Key = if KeyOn[Operator] ~= 0 then 1 else 0
				if KeyState[Operator] ~= Key then
					KeyState[Operator] = Key
					if Key ~= 0 then
						StartAttack(Operator, false)
					else
						StartRelease(Operator)
					end
				end

				-- Active until quiet after the release
				if State[Operator] ~= Release or Attenuation[Operator] < EgQuiet then
					ChannelActive = true
				end
			end
			Active[Channel] = ChannelActive
		end
	end

	-- clock_ssg_eg_state, for an operator with SSG-EG enabled
	const function ClockSsgEg(Operator: number)
		-- Work only happens once the attenuation crosses above 0x200
		if Attenuation[Operator] < 0x200 then
			return
		end

		const Mode = SsgMode[Operator]
		if Mode % 2 == 1 then
			-- Hold modes: the inverted flag takes the end state (0 for modes 1 and 7, 1 for 3 and 5)
			const Inverted = (Mode // 4 + Mode // 2) % 2
			SsgInverted[Operator] = Inverted
			if State[Operator] ~= Attack then
				Attenuation[Operator] = if Inverted ~= 0 then 0x200 else 0x3FF
			end
		else
			-- Continuous modes: toggle in the alternating modes, restart the attack from decay or sustain
			if Mode // 2 % 2 == 1 then
				SsgInverted[Operator] = 1 - SsgInverted[Operator]
			end
			if State[Operator] == Decay or State[Operator] == Sustain then
				StartAttack(Operator, true)
			end
			-- The phase restarts in modes 0 and 4
			if Mode // 2 % 2 == 0 then
				Phase[Operator] = 0
			end
		end

		-- In all modes the release forces the maximum attenuation
		if State[Operator] == Release then
			Attenuation[Operator] = 0x3FF
		end
	end

	-- clock_envelope; Counter is the envelope counter divided by 4
	const function ClockEnvelope(Operator: number, Counter: number)
		local CurrentState = State[Operator]
		const Current = Attenuation[Operator]
		if CurrentState == Attack and Current == 0 then
			CurrentState = Decay
		end
		-- Immediately after the attack -> decay transition: a sustain level of 0 skips the decay
		if CurrentState == Decay and Current >= SustainLevel[Operator] then
			CurrentState = Sustain
		end
		State[Operator] = CurrentState

		const Rate = Rates[(Operator - 1) * 4 + CurrentState]
		if Rate == 0 then
			return
		end

		-- The counter as a 5.11 fixed point number; only its low bits are read, so the uint32 wrap is moot
		const RateShift = Rate // 4
		const Shifted = Counter * PowersOfTwo[RateShift]
		if Shifted % 2048 ~= 0 then
			return
		end

		const Bits = Shifted // PowersOfTwo[if RateShift <= 11 then 11 else RateShift] % 8
		const Increment = IncrementTable[Rate + 1] // SixteenPowers[Bits] % 16

		if CurrentState == Attack then
			-- Attack rates of 62 and 63 do not increment once past the key on
			if Rate < 62 then
				Attenuation[Operator] = (Current + (((-Current - 1) * Increment) % TwoPow32) // 16) % 0x10000
			end
		else
			local Next = Current
			if not SsgEnabled[Operator] then
				Next += Increment
			elseif Current < 0x200 then
				-- SSG-EG only applies below the mid-point, at 4x
				Next += 4 * Increment
			end
			if Next >= 0x400 then
				Next = 0x3FF
			end
			Attenuation[Operator] = Next
		end
	end

	-- compute_volume: the 14-bit signed volume of an operator at Phase (modulated) and AM offset
	const function ComputeVolume(Operator: number, ModulatedPhase: number, AmOffset: number): number
		const Current = Attenuation[Operator]
		-- Effectively off
		if Current > EgQuiet then
			return 0
		end

		const Index = ModulatedPhase % 1024

		-- envelope_attenuation: inverted by SSG-EG, plus AM and total level, at most 0x3FF
		local Envelope = Current
		if SsgInverted[Operator] ~= 0 then
			Envelope = (0x200 - Envelope) % 0x400
		end
		if AmEnabled[Operator] then
			Envelope += AmOffset
		end
		Envelope += TotalLevel[Operator]
		if Envelope > 0x3FF then
			Envelope = 0x3FF
		end

		-- A 5.8 attenuation to 13-bit linear volume
		const Combined = SineAttenuation[Index] + Envelope * 4
		const Volume = PowerTable[Combined % 256] // PowersOfTwo[Combined // 256]
		return if Index >= 512 then -Volume else Volume
	end

	-- clock_noise_and_lfo: returns the LFO's raw PM value
	const function ClockLfo(): number
		if not LfoEnabled then
			-- A disabled LFO keeps its counter at 0, where the AM value is 0x3F
			LfoCounter = 0
			LfoAm = 0x3F
			return 0
		end

		const Subcount = LfoCounter % 256
		LfoCounter += 1
		-- The off-by-one of ymfm's hardware tests: the maximum rate is faster than published
		if Subcount >= LfoMaxCount[LfoRate] then
			LfoCounter += 0x101 - Subcount
		end

		-- The AM value is bits 8-13 (inverted in the first half of its period), the PM value bits 10-12
		LfoAm = LfoCounter // 256 % 64
		if LfoCounter // 16384 % 2 == 0 then
			LfoAm = 63 - LfoAm
		end

		local Pm = LfoCounter // 1024 % 8
		if LfoCounter // 8192 % 2 == 1 then
			Pm = 7 - Pm
		end
		return if LfoCounter // 16384 % 2 == 1 then -Pm else Pm
	end

	-- check_interrupts
	const function CheckInterrupts()
		const Previous = IrqState
		IrqState = bit32.btest(Status, IrqMask)
		if Previous ~= IrqState then
			UpdateIrq(IrqState)
		end
	end

	const function SetResetStatus(Set: number, Reset: number)
		Status = bit32.band(bit32.bor(Status, Set), bit32.bnot(bit32.bor(Reset, StatusBusy)))
		CheckInterrupts()
	end

	const function SetIrqMask(Mask: number)
		IrqMask = Mask
		CheckInterrupts()
	end

	const function UpdateTimer(Timer: number, Enable: boolean, Delta: number)
		-- A timer that is enabled and not running starts with the period from the registers
		if Enable and not TimerRunning[Timer] then
			const Period = if Timer == 0 then 1024 - (Reg[0x24] * 4 + Reg[0x25] % 4) else 16 * (256 - Reg[0x26])
			SetTimer(Timer, (Period + Delta) * SampleClocks)
			TimerRunning[Timer] = true
		elseif not Enable then
			SetTimer(Timer, 0)
			TimerRunning[Timer] = false
		end
	end

	-- engine_timer_expired
	const function TimerExpired(Timer: number)
		if Timer == 0 and Reg[0x27] // 4 % 2 == 1 then
			SetResetStatus(StatusTimerA, 0)
		elseif Timer == 1 and Reg[0x27] // 8 % 2 == 1 then
			SetResetStatus(StatusTimerB, 0)
		end

		TimerRunning[Timer] = false
		UpdateTimer(Timer, true, 0)
	end

	-- engine_mode_write: the mode register write that reset and loads the timers
	const function WriteMode(Value: number)
		Modified = true
		Reg[0x27] = Value

		local ResetMask = 0
		if Value // 32 % 2 == 1 then
			ResetMask += StatusTimerB
		end
		if Value // 16 % 2 == 1 then
			ResetMask += StatusTimerA
		end
		SetResetStatus(0, ResetMask)

		-- Timer B's multiplier of 16 is free-running, so its first tick is shorter
		UpdateTimer(1, Value // 2 % 2 == 1, -(TotalClocks % 16))
		UpdateTimer(0, Value % 2 == 1, 0)
	end

	-- fm_engine_base::write for every register but the mode register
	const function Write(RegisterNumber: number, Value: number)
		if RegisterNumber == 0x27 then
			WriteMode(Value)
			return
		end

		Modified = true

		if RegisterNumber // 16 % 16 == 0xA then
			-- Frequency registers are latched pairs: the upper half only latches, the lower half applies it
			if RegisterNumber % 4 == 3 then
				return
			end
			const Latch = 0xB8 + RegisterNumber // 8 % 2
			if RegisterNumber // 4 % 2 == 1 then
				Reg[Latch] = Value % 64
			else
				Reg[RegisterNumber] = Value
				Reg[RegisterNumber + 4] = Reg[Latch]
			end
			return
		elseif RegisterNumber % 256 // 8 == 0x17 then
			-- 0xB8-0xBF are used internally
			return
		end

		Reg[RegisterNumber] = Value

		if RegisterNumber == 0x28 then
			local Channel = Value % 4
			if Channel == 3 then
				return
			end
			Channel += Value // 4 % 2 * 3
			const Mask = Value // 16
			const Base = Channel * 4
			for Slot = 1, 4 do
				KeyOn[Base + Slot] = Mask // PowersOfTwo[Slot - 1] % 2
			end
		end
	end

	-- fm_engine_base::clock
	const function Clock(): number
		TotalClocks = (TotalClocks + 1) % 256

		-- Prepare after a change, and every 4096 samples to catch ending notes
		local PrepareNow = Modified
		if not PrepareNow then
			PrepareNow = PrepareCount >= 4096
			PrepareCount += 1
		end
		if PrepareNow then
			Prepare()
			Modified = false
			PrepareCount = 0
		end

		-- The envelope divider is 3: the low 2 bits count 0-2 and carry into the rest
		EnvCounter += 1
		if EnvCounter % 4 == 3 then
			EnvCounter += 1
		end
		if EnvCounter >= TwoPow32 then
			EnvCounter -= TwoPow32
		end

		const RawPm = ClockLfo()
		const EnvelopeClock = EnvCounter % 4 == 0
		const EnvelopeCounter = EnvCounter // 4

		for Channel = 1, ChannelCount do
			Feedback0[Channel] = Feedback1[Channel]
			Feedback1[Channel] = FeedbackIn[Channel]
		end

		for Operator = 1, OperatorCount do
			if SsgEnabled[Operator] then
				ClockSsgEg(Operator)
			else
				SsgInverted[Operator] = 0
			end

			if EnvelopeClock then
				ClockEnvelope(Operator, EnvelopeCounter)
			end

			local Step = PhaseStep[Operator]
			if Step < 0 then
				Step = ComputePhaseStep(Operator, RawPm)
			end
			Phase[Operator] = (Phase[Operator] + Step) % TwoPow32
		end

		return EnvCounter
	end

	-- opout of fm_channel::output_4op, indexed 1-8 for ymfm's 0-7
	const Opout: { number } = table.create(8, 0)

	-- fm_engine_base::output with rshift 1 and clipmax 32767: fm_channel::output_4op of the active channels
	const function Output(AllChannels: boolean): (number, number)
		local Left = 0
		local Right = 0

		for Channel = 1, if AllChannels then ChannelCount else 3 do
			if not Active[Channel] then
				continue
			end

			const Base = (Channel - 1) * 4
			const AmOffset = LfoAm * 2 // AmDivisor[Channel]

			-- Operator 1 has optional self-feedback; its output is next sample's feedback input
			local Modulation = 0
			const Level = FeedbackLevel[Channel]
			if Level ~= 0 then
				Modulation = (Feedback0[Channel] + Feedback1[Channel]) // PowersOfTwo[10 - Level]
			end
			const Op1Value = ComputeVolume(Base + 1, Phase[Base + 1] // 1024 + Modulation, AmOffset)
			FeedbackIn[Channel] = Op1Value

			const ToLeft = OutputLeft[Channel]
			const ToRight = OutputRight[Channel]
			if not ToLeft and not ToRight then
				continue
			end

			const Algo = Algorithm[Channel] + 1
			Opout[1] = 0
			Opout[2] = Op1Value
			Opout[3] = ComputeVolume(Base + 2, Phase[Base + 2] // 1024 + Opout[AlgorithmOp2In[Algo] + 1] // 2, AmOffset)
			Opout[6] = Opout[2] + Opout[3]
			Opout[4] = ComputeVolume(Base + 3, Phase[Base + 3] // 1024 + Opout[AlgorithmOp3In[Algo] + 1] // 2, AmOffset)
			Opout[7] = Opout[2] + Opout[4]
			Opout[8] = Opout[3] + Opout[4]

			local Result = ComputeVolume(Base + 4, Phase[Base + 4] // 1024 + Opout[AlgorithmOp4In[Algo] + 1] // 2, AmOffset) // 2
			if AlgorithmOut1[Algo] then
				Result = math.clamp(Result + Opout[2] // 2, -32768, 32767)
			end
			if AlgorithmOut2[Algo] then
				Result = math.clamp(Result + Opout[3] // 2, -32768, 32767)
			end
			if AlgorithmOut3[Algo] then
				Result = math.clamp(Result + Opout[4] // 2, -32768, 32767)
			end

			if ToLeft then
				Left += Result
			end
			if ToRight then
				Right += Result
			end
		end

		return Left, Right
	end

	-- opn_registers_base::reset and fm_engine_base::reset
	const function Reset()
		SetResetStatus(0, 0xFF)

		for Index = 0, RegisterCount - 1 do
			Reg[Index] = 0
		end
		-- Output on both channels by default
		for Index = 0, 2 do
			Reg[0xB4 + Index] = 0xC0
			Reg[0x1B4 + Index] = 0xC0
		end

		-- The mode register write has side effects (timers)
		WriteMode(0)

		for Channel = 1, ChannelCount do
			Feedback0[Channel] = 0
			Feedback1[Channel] = 0
			FeedbackIn[Channel] = 0
		end

		for Operator = 1, OperatorCount do
			Phase[Operator] = 0
			Attenuation[Operator] = 0x3FF
			State[Operator] = Release
			SsgInverted[Operator] = 0
			KeyState[Operator] = 0
			KeyOn[Operator] = 0
		end
	end

	-- fm_engine_base::save_restore: the engine state, the registers, the channels, the operators
	const function Serialize(Write: (Value: number) -> ())
		Write(EnvCounter)
		Write(Status)
		Write(IrqMask)
		Write(if IrqState then 1 else 0)
		Write(if TimerRunning[0] then 1 else 0)
		Write(if TimerRunning[1] then 1 else 0)
		Write(TotalClocks)

		Write(LfoCounter % TwoPow32)
		Write(LfoAm)
		for Index = 0, RegisterCount - 1 do
			Write(Reg[Index])
		end

		for Channel = 1, ChannelCount do
			Write(Feedback0[Channel])
			Write(Feedback1[Channel])
			Write(FeedbackIn[Channel])
		end

		for Operator = 1, OperatorCount do
			Write(Phase[Operator])
			Write(Attenuation[Operator])
			Write(State[Operator])
			Write(SsgInverted[Operator])
			Write(KeyState[Operator])
			Write(KeyOn[Operator])
		end
	end

	const function Deserialize(Read: () -> number)
		EnvCounter = Read()
		Status = Read()
		IrqMask = Read()
		IrqState = Read() ~= 0
		TimerRunning[0] = Read() ~= 0
		TimerRunning[1] = Read() ~= 0
		TotalClocks = Read()

		LfoCounter = Read()
		LfoAm = Read()
		for Index = 0, RegisterCount - 1 do
			Reg[Index] = Read()
		end

		for Channel = 1, ChannelCount do
			Feedback0[Channel] = Read()
			Feedback1[Channel] = Read()
			FeedbackIn[Channel] = Read()
		end

		for Operator = 1, OperatorCount do
			Phase[Operator] = Read()
			Attenuation[Operator] = Read()
			State[Operator] = Read()
			SsgInverted[Operator] = Read()
			KeyState[Operator] = Read()
			KeyOn[Operator] = Read()
		end

		-- invalidate_caches
		Modified = true
	end

	return {
		Reset = Reset,
		Write = Write,
		Clock = Clock,
		Output = Output,
		TimerExpired = TimerExpired,
		SetResetStatus = SetResetStatus,
		SetIrqMask = SetIrqMask,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewFmEngine
