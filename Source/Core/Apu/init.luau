--!optimize 2
--!native

--[[
	2A03 APU, a port of MesenCE's NesApu: channels are caught up lazily (Run) when a register is
	accessed, an IRQ may fire, the frame counter steps, or the 10000-cycle audio block ends.

	Owned State
		CurrentCycle/PreviousCycle: cycles into the current audio block, and how far the channels have run.
		CurrentCycle advances once per CPU cycle (MesenCE's NesApu::Exec), so it is derived from the CPU
		cycle count (minus BlockBase) when needed instead of being incremented: Clock is only called on the
		cycles where Exec's checks act, and returns the next such CPU cycle. Anything that resets the
		schedule (Run, DMC DMA reads) asks the CPU for a Clock on the next cycle (RequestClock).
]]

const Cartridge = require("@Core/Cartridge")
const SaveState = require("@Core/SaveState")
const NewSquare = require("@self/Square")
const NewTriangle = require("@self/Triangle")
const NewNoise = require("@self/Noise")
const NewDmc = require("@self/Dmc")
const NewFrameCounter = require("@self/FrameCounter")
const ReportApuVoices = require("@self/Voices")

const CycleLength = 10000
const HalfFrame = 2
const FrameCounterIrq = 2
const DmcIrq = 4

export type Environment = {
	Region: string,
	AddDelta: (Channel: number, Time: number, Delta: number) -> (),
	EndAudioBlock: (Time: number) -> (),
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	HasIrqSource: (Source: number) -> boolean,
	GetCycleCount: () -> number,
	RequestClock: () -> (),
	StartDmcTransfer: () -> (),
	StopDmcTransfer: () -> (),
	GetOpenBus: () -> number,
	GetInternalOpenBus: () -> number,
	-- Clocks the mapper's expansion audio through a CPU cycle before an audio block ends
	CatchUpExpansionAudio: ((CpuCycle: number) -> ())?,
}

export type Apu = {
	EndFrame: () -> (),
	Clock: (CpuCycle: number) -> number,
	ReadStatus: (Address: number) -> number,
	WriteStatus: (Address: number, Value: number) -> (),
	WriteSquare1: (Address: number, Value: number) -> (),
	WriteSquare2: (Address: number, Value: number) -> (),
	WriteTriangle: (Address: number, Value: number) -> (),
	WriteNoise: (Address: number, Value: number) -> (),
	WriteDmc: (Address: number, Value: number) -> (),
	WriteFrameCounter: (Address: number, Value: number) -> (),
	GetDmcReadAddress: () -> number,
	SetDmcReadBuffer: (Value: number) -> (),
	AddExpansionAudioDeltaAt: (Channel: number, CpuCycle: number, Delta: number) -> (),
	-- The channels as they sound now, as of the last audio block end
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	Reset: (SoftReset: boolean) -> (),
	Serialize: (Writer: SaveState.Writer) -> (),
	Deserialize: (Reader: SaveState.Reader) -> (),
	Square1: NewSquare.Square,
	Square2: NewSquare.Square,
	Triangle: NewTriangle.Triangle,
	Noise: NewNoise.Noise,
	Dmc: NewDmc.Dmc,
}

const function NewApu(Env: Environment): Apu
	-- Dendy uses NTSC APU timings
	const IsNtscApu = Env.Region ~= "Pal"
	const AddDelta = Env.AddDelta

	local CurrentCycle = 0
	local PreviousCycle = 0
	local NeedToRunFlag = false
	-- CurrentCycle at which NeedToRun must be evaluated next; reset to 0 whenever state it depends on changes
	local NextCheckCycle = 0
	-- CPU cycle count at CurrentCycle 0 of the current block, set on the first Clock after a reset
	local BlockBase = 0
	local BlockBaseSet = false
	const RequestClock = Env.RequestClock
	const GetCycleCount = Env.GetCycleCount
	const CatchUpExpansionAudio = Env.CatchUpExpansionAudio

	-- Brings CurrentCycle to the current CPU cycle (for accesses between Clock calls)
	const function SyncCycle()
		CurrentCycle = GetCycleCount() - BlockBase
	end

	const function SetNeedToRun()
		NeedToRunFlag = true
	end

	const Square1 = NewSquare(0, true, false, AddDelta, SetNeedToRun)
	const Square2 = NewSquare(1, false, false, AddDelta, SetNeedToRun)
	const Triangle = NewTriangle(AddDelta, SetNeedToRun)
	const Noise = NewNoise(IsNtscApu, AddDelta, SetNeedToRun)
	const Dmc = NewDmc({
		IsNtscApu = IsNtscApu,
		AddDelta = AddDelta,
		SetIrqSource = Env.SetIrqSource,
		ClearIrqSource = Env.ClearIrqSource,
		GetCycleCount = Env.GetCycleCount,
		StartDmcTransfer = Env.StartDmcTransfer,
		StopDmcTransfer = Env.StopDmcTransfer,
	})

	const function FrameCounterTick(Type: number)
		-- Quarter and half frames clock the envelopes and the linear counter
		Square1.TickEnvelope()
		Square2.TickEnvelope()
		Triangle.TickLinearCounter()
		Noise.TickEnvelope()

		if Type == HalfFrame then
			-- Half frames also clock the length counters and sweeps
			Square1.TickLengthCounter()
			Square2.TickLengthCounter()
			Triangle.TickLengthCounter()
			Noise.TickLengthCounter()
			Square1.TickSweep()
			Square2.TickSweep()
		end
	end

	const FrameCounter = NewFrameCounter({
		IsNtscApu = IsNtscApu,
		FrameCounterTick = FrameCounterTick,
		SetIrqSource = Env.SetIrqSource,
		ClearIrqSource = Env.ClearIrqSource,
		GetCycleCount = Env.GetCycleCount,
	})

	const function Run()
		NextCheckCycle = 0
		RequestClock()
		local CyclesToRun = CurrentCycle - PreviousCycle
		while CyclesToRun > 0 do
			const CyclesRan, Remaining = FrameCounter.Run(CyclesToRun)
			PreviousCycle += CyclesRan
			CyclesToRun = Remaining

			-- Length reloads from $4003/$4007/$400B/$400F apply after the frame counter clocked them
			Square1.ReloadLengthCounter()
			Square2.ReloadLengthCounter()
			Noise.ReloadLengthCounter()
			Triangle.ReloadLengthCounter()

			Square1.Run(PreviousCycle)
			Square2.Run(PreviousCycle)
			Noise.Run(PreviousCycle)
			Triangle.Run(PreviousCycle)
			Dmc.Run(PreviousCycle)
		end
	end

	const function NeedToRun(): boolean
		if Dmc.NeedToRun() or NeedToRunFlag then
			-- Length counter changes and running DMC transfers need every cycle
			NeedToRunFlag = false
			return true
		end
		const CyclesToRun = CurrentCycle - PreviousCycle
		return FrameCounter.NeedToRun(CyclesToRun) or Dmc.IrqPending(CyclesToRun)
	end

	const function EndBlock(CpuCycle: number)
		if CatchUpExpansionAudio then
			CatchUpExpansionAudio(CpuCycle)
		end
		Run()
		Square1.EndFrame()
		Square2.EndFrame()
		Triangle.EndFrame()
		Noise.EndFrame()
		Dmc.EndFrame()
		Env.EndAudioBlock(CurrentCycle)
		CurrentCycle = 0
		PreviousCycle = 0
		BlockBase = CpuCycle
	end

	-- The end of a video frame also ends the audio block
	const function EndFrame()
		SyncCycle()
		EndBlock(GetCycleCount())
	end

	-- MesenCE's NesApu::Exec for CPU cycle CpuCycle; returns the next CPU cycle that needs it
	const function Clock(CpuCycle: number): number
		if not BlockBaseSet then
			BlockBase = CpuCycle - CurrentCycle - 1
			BlockBaseSet = true
		end

		CurrentCycle = CpuCycle - BlockBase
		if CurrentCycle == CycleLength - 1 then
			Dmc.ProcessClock()
			EndBlock(CpuCycle)
		elseif CurrentCycle >= NextCheckCycle then
			if NeedToRun() then
				Run()
				-- A playing DMC sample makes MesenCE run the APU every cycle, but between DMC timer ticks
				-- (and frame counter steps) those runs change nothing observable
				if not NeedToRunFlag and Dmc.GetStatus() and not Dmc.HasPendingDelay() then
					const FrameCounterCycles = FrameCounter.GetCyclesUntilNeedToRun()
					if FrameCounterCycles > 0 then
						NextCheckCycle = CurrentCycle + math.min(Dmc.GetCyclesUntilTick(), PreviousCycle + FrameCounterCycles - CurrentCycle)
					end
				end
			else
				-- Nothing can need the APU before the frame counter's next step (the DMC is idle: its
				-- NeedToRun returned false, so it has no bytes left and no pending delay)
				NextCheckCycle = PreviousCycle + FrameCounter.GetCyclesUntilNeedToRun()
			end
		end

		if CurrentCycle >= NextCheckCycle then
			return CpuCycle + 1
		end
		return BlockBase + math.min(NextCheckCycle, CycleLength - 1)
	end

	-- $4015 and $4018-$401A reads (test mode registers are disabled)
	const function ReadStatus(Address: number): number
		SyncCycle()
		Run()
		if Address ~= 0x4015 then
			return Env.GetOpenBus()
		end

		const Status = bit32.bor(
			if Square1.GetStatus() then 0x01 else 0,
			if Square2.GetStatus() then 0x02 else 0,
			if Triangle.GetStatus() then 0x04 else 0,
			if Noise.GetStatus() then 0x08 else 0,
			if Dmc.GetStatus() then 0x10 else 0,
			if FrameCounter.GetIrqFlag() then 0x40 else 0,
			if Env.HasIrqSource(DmcIrq) then 0x80 else 0,
			bit32.band(Env.GetInternalOpenBus(), 0x20)
		)

		-- Reading $4015 clears the frame counter interrupt
		Env.ClearIrqSource(FrameCounterIrq)
		return Status
	end

	const function WriteStatus(_Address: number, Value: number)
		SyncCycle()
		Run()
		-- Clear the DMC interrupt before enabling the DMC (which can raise it)
		Env.ClearIrqSource(DmcIrq)
		Square1.SetEnabled(bit32.btest(Value, 0x01))
		Square2.SetEnabled(bit32.btest(Value, 0x02))
		Triangle.SetEnabled(bit32.btest(Value, 0x04))
		Noise.SetEnabled(bit32.btest(Value, 0x08))
		Dmc.SetEnabled(bit32.btest(Value, 0x10))
	end

	-- Channel register writes catch the APU up first (MesenCE's channel WriteRam)
	const function WriteSquare1(Address: number, Value: number)
		SyncCycle()
		Run()
		Square1.WriteRegister(Address, Value)
	end

	const function WriteSquare2(Address: number, Value: number)
		SyncCycle()
		Run()
		Square2.WriteRegister(Address, Value)
	end

	const function WriteTriangle(Address: number, Value: number)
		SyncCycle()
		Run()
		Triangle.WriteRegister(Address, Value)
	end

	const function WriteNoise(Address: number, Value: number)
		SyncCycle()
		Run()
		Noise.WriteRegister(Address, Value)
	end

	const function WriteDmc(Address: number, Value: number)
		SyncCycle()
		Run()
		Dmc.WriteRegister(Address, Value)
	end

	const function WriteFrameCounter(_Address: number, Value: number)
		SyncCycle()
		Run()
		FrameCounter.WriteRegister(Value)
	end

	-- A level change made by the mapper's clock of CPU cycle CpuCycle (of the current block). MesenCE runs
	-- mapper clocks before NesApu::Exec in each cycle, so they see the previous cycle's CurrentCycle (0
	-- after a block ended).
	const function AddExpansionAudioDeltaAt(Channel: number, CpuCycle: number, Delta: number)
		AddDelta(Channel, CpuCycle - BlockBase - 1, Delta)
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		ReportApuVoices(Report, Env.Region, Square1, Square2, Triangle, Noise, Dmc.GetOutput())
	end

	-- The DMC reads its timer when the DMA byte arrives, so the APU is brought up to the current cycle
	-- first (MesenCE runs it every cycle while a sample plays); the byte can restart the sample
	const function SetDmcReadBuffer(Value: number)
		SyncCycle()
		Run()
		Dmc.SetReadBuffer(Value)
		NextCheckCycle = 0
		RequestClock()
	end

	const function Reset(SoftReset: boolean)
		CurrentCycle = 0
		PreviousCycle = 0
		NextCheckCycle = 0
		BlockBaseSet = false
		Square1.Reset(SoftReset)
		Square2.Reset(SoftReset)
		Triangle.Reset(SoftReset)
		Noise.Reset(SoftReset)
		Dmc.Reset(SoftReset)
		FrameCounter.Reset(SoftReset)
	end

	Reset(false)

	-- Saves the cycle bookkeeping, every channel and the frame counter. Not saved: NextCheckCycle, a
	-- schedule the next Clock recomputes, and the region tables, callbacks and IRQ lines (owned by the CPU).
	const function Serialize(Writer: SaveState.Writer)
		const Write = Writer.Write

		Write(CurrentCycle)
		Write(PreviousCycle)
		Write(if NeedToRunFlag then 1 else 0)
		Write(BlockBase)
		Write(if BlockBaseSet then 1 else 0)
		Square1.Serialize(Write)
		Square2.Serialize(Write)
		Triangle.Serialize(Write)
		Noise.Serialize(Write)
		Dmc.Serialize(Write)
		FrameCounter.Serialize(Write)
	end

	const function Deserialize(Reader: SaveState.Reader)
		const Read = Reader.Read

		CurrentCycle = Read()
		PreviousCycle = Read()
		NeedToRunFlag = Read() ~= 0
		BlockBase = Read()
		BlockBaseSet = Read() ~= 0
		Square1.Deserialize(Read)
		Square2.Deserialize(Read)
		Triangle.Deserialize(Read)
		Noise.Deserialize(Read)
		Dmc.Deserialize(Read)
		FrameCounter.Deserialize(Read)

		-- The next Clock recomputes the schedule
		NextCheckCycle = 0
		RequestClock()
	end

	return {
		EndFrame = EndFrame,
		Clock = Clock,
		ReadStatus = ReadStatus,
		WriteStatus = WriteStatus,
		WriteSquare1 = WriteSquare1,
		WriteSquare2 = WriteSquare2,
		WriteTriangle = WriteTriangle,
		WriteNoise = WriteNoise,
		WriteDmc = WriteDmc,
		WriteFrameCounter = WriteFrameCounter,
		GetDmcReadAddress = Dmc.GetReadAddress,
		SetDmcReadBuffer = SetDmcReadBuffer,
		AddExpansionAudioDeltaAt = AddExpansionAudioDeltaAt,
		ReportVoices = ReportVoices,
		Reset = Reset,
		Serialize = Serialize,
		Deserialize = Deserialize,
		Square1 = Square1,
		Square2 = Square2,
		Triangle = Triangle,
		Noise = Noise,
		Dmc = Dmc,
	}
end

return NewApu
