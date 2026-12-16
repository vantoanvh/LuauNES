--!optimize 2
--!native

--[[
	APU delta modulation channel, a port of MesenCE's DeltaModulationChannel (with its ApuTimer),
	including its DMA start/abort delays. The owner runs the APU up to date before forwarding register writes.
	Unlike MesenCE, a $4010 write on the cycle the timer reloads reloads it with the new period.
]]

const PeriodsNtsc = { [0] = 428, 380, 340, 320, 286, 254, 226, 214, 190, 160, 142, 128, 106, 84, 72, 54 }
const PeriodsPal = { [0] = 398, 354, 316, 298, 276, 236, 210, 198, 176, 148, 132, 118, 98, 78, 66, 50 }
const DmcChannel = 4
const DmcIrq = 4

export type Environment = {
	IsNtscApu: boolean,
	AddDelta: (Channel: number, Time: number, Delta: number) -> (),
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	GetCycleCount: () -> number,
	StartDmcTransfer: () -> (),
	StopDmcTransfer: () -> (),
}

export type Dmc = {
	Run: (TargetCycle: number) -> (),
	Reset: (SoftReset: boolean) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	SetEnabled: (Enabled: boolean) -> (),
	SetReadBuffer: (Value: number) -> (),
	GetReadAddress: () -> number,
	IrqPending: (CyclesToRun: number) -> boolean,
	NeedToRun: () -> boolean,
	ProcessClock: () -> (),
	GetCyclesUntilTick: () -> number,
	HasPendingDelay: () -> boolean,
	GetStatus: () -> boolean,
	EndFrame: () -> (),
	GetOutput: () -> number,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewDmc(Env: Environment): Dmc
	const AddDelta = Env.AddDelta
	const Periods = if Env.IsNtscApu then PeriodsNtsc else PeriodsPal

	local PreviousCycle = 0
	-- The cycle of the timer's last reload
	local ReloadCycle = -1
	local Timer = 0
	local Period = 0
	local LastOutput = 0

	local SampleAddress = 0
	local SampleLength = 0
	local OutputLevel = 0
	local IrqEnabled = false
	local LoopFlag = false
	local CurrentAddress = 0
	local BytesRemaining = 0
	local ReadBuffer = 0
	local BufferEmpty = true
	local ShiftRegister = 0
	local BitsRemaining = 0
	local SilenceFlag = true
	local NeedToRun = false
	local DisableDelay = 0
	local TransferStartDelay = 0

	const function AddOutput(Output: number)
		if Output ~= LastOutput then
			AddDelta(DmcChannel, PreviousCycle, Output - LastOutput)
			LastOutput = Output
		end
	end

	const function InitSample()
		CurrentAddress = SampleAddress
		BytesRemaining = SampleLength
		NeedToRun = NeedToRun or BytesRemaining > 0
	end

	const function StartDmcTransfer()
		if BufferEmpty and BytesRemaining > 0 then
			Env.StartDmcTransfer()
		end
	end

	const function ProcessClock()
		if DisableDelay ~= 0 then
			DisableDelay -= 1
			if DisableDelay == 0 then
				BytesRemaining = 0
				-- Abort any transfer that has not fully started
				Env.StopDmcTransfer()
			end
		end

		if TransferStartDelay ~= 0 then
			TransferStartDelay -= 1
			if TransferStartDelay == 0 then
				StartDmcTransfer()
			end
		end

		NeedToRun = DisableDelay ~= 0 or TransferStartDelay ~= 0 or BytesRemaining ~= 0
	end

	const function Run(TargetCycle: number)
		while true do
			const CyclesToRun = TargetCycle - PreviousCycle
			if CyclesToRun <= Timer then
				Timer -= CyclesToRun
				PreviousCycle = TargetCycle
				return
			end
			PreviousCycle += Timer + 1
			ReloadCycle = PreviousCycle
			Timer = Period

			if not SilenceFlag then
				if bit32.btest(ShiftRegister, 0x01) then
					if OutputLevel <= 125 then
						OutputLevel += 2
					end
				elseif OutputLevel >= 2 then
					OutputLevel -= 2
				end
				ShiftRegister = bit32.rshift(ShiftRegister, 1)
			end

			BitsRemaining -= 1
			if BitsRemaining == 0 then
				BitsRemaining = 8
				if BufferEmpty then
					SilenceFlag = true
				else
					SilenceFlag = false
					ShiftRegister = ReadBuffer
					BufferEmpty = true
					NeedToRun = true
					-- Right after a $4015 enable, the DMA is started by ProcessClock instead
					if TransferStartDelay == 0 then
						StartDmcTransfer()
					end
				end
			end

			AddOutput(OutputLevel)
		end
	end

	const function Reset(SoftReset: boolean)
		PreviousCycle = 0
		ReloadCycle = -1
		LastOutput = 0

		if not SoftReset then
			-- At power on the sample address is $C000 and the length 1; reset keeps them
			SampleAddress = 0xC000
			SampleLength = 1
		end

		OutputLevel = 0
		IrqEnabled = false
		LoopFlag = false
		CurrentAddress = 0
		BytesRemaining = 0
		ReadBuffer = 0
		BufferEmpty = true
		ShiftRegister = 0
		BitsRemaining = 8
		SilenceFlag = true
		NeedToRun = false
		TransferStartDelay = 0
		DisableDelay = 0

		Period = Periods[0] - 1
		-- The DMC does not tick on the first cycle
		Timer = Period
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x4
		if Register == 0 then
			IrqEnabled = bit32.btest(Value, 0x80)
			LoopFlag = bit32.btest(Value, 0x40)
			Period = Periods[Value % 0x10] - 1
			if ReloadCycle == PreviousCycle then
				Timer = Period
			end
			if not IrqEnabled then
				Env.ClearIrqSource(DmcIrq)
			end
		elseif Register == 1 then
			-- $4011 applies the new level right away
			OutputLevel = Value % 0x80
			AddOutput(OutputLevel)
		elseif Register == 2 then
			SampleAddress = bit32.bor(0xC000, bit32.lshift(Value, 6))
		else
			SampleLength = bit32.bor(bit32.lshift(Value, 4), 0x0001)
		end
	end

	const function SetEnabled(Enabled: boolean)
		if not Enabled then
			if DisableDelay == 0 then
				-- Disabling takes effect after 1 APU cycle; a DMA starting meanwhile is cancelled
				DisableDelay = if bit32.btest(Env.GetCycleCount(), 0x01) then 3 else 2
			end
			NeedToRun = true
		elseif BytesRemaining == 0 then
			InitSample()
			-- The start delay depends on odd/even cycles (dmc_dma_start_test)
			TransferStartDelay = if bit32.btest(Env.GetCycleCount(), 0x01) then 3 else 2
			NeedToRun = true
		end
	end

	const function SetReadBuffer(Value: number)
		if BytesRemaining > 0 then
			ReadBuffer = Value
			BufferEmpty = false

			-- The address wraps from $FFFF to $8000
			CurrentAddress = (CurrentAddress + 1) % 0x10000
			if CurrentAddress == 0 then
				CurrentAddress = 0x8000
			end

			BytesRemaining -= 1
			if BytesRemaining == 0 then
				if LoopFlag then
					-- Looped samples never raise the IRQ
					InitSample()
				elseif IrqEnabled then
					Env.SetIrqSource(DmcIrq)
				end
			end
		end

		if SampleLength == 1 and not LoopFlag and BitsRemaining == 1 and Timer < 2 then
			-- The DMA ended on the APU cycle before the bit counter reset: a DMA starts and aborts 1 cycle later
			ShiftRegister = ReadBuffer
			BufferEmpty = false
			InitSample()
			DisableDelay = 3
		end
	end

	const function GetReadAddress(): number
		return CurrentAddress
	end

	const function IrqPending(CyclesToRun: number): boolean
		if IrqEnabled and BytesRemaining > 0 then
			const CyclesToEmptyBuffer = (BitsRemaining + (BytesRemaining - 1) * 8) * Period
			return CyclesToRun >= CyclesToEmptyBuffer
		end
		return false
	end

	const function GetNeedToRun(): boolean
		if NeedToRun then
			ProcessClock()
		end
		return NeedToRun
	end

	const function GetStatus(): boolean
		return BytesRemaining > 0
	end

	const function EndFrame()
		ReloadCycle -= PreviousCycle
		PreviousCycle = 0
	end

	const function GetOutput(): number
		return LastOutput
	end

	-- Cycles from the last run to the next timer tick
	const function GetCyclesUntilTick(): number
		return Timer + 1
	end

	-- A start or disable delay counts down every cycle
	const function HasPendingDelay(): boolean
		return DisableDelay ~= 0 or TransferStartDelay ~= 0
	end

	-- Everything is saved: Period is set by $4010 writes and cannot be derived. The IRQ line and the CPU's
	-- DMA state belong to the CPU.
	const function Serialize(Write: (Value: number) -> ())
		Write(PreviousCycle)
		Write(ReloadCycle)
		Write(Timer)
		Write(Period)
		Write(LastOutput)
		Write(SampleAddress)
		Write(SampleLength)
		Write(OutputLevel)
		Write(if IrqEnabled then 1 else 0)
		Write(if LoopFlag then 1 else 0)
		Write(CurrentAddress)
		Write(BytesRemaining)
		Write(ReadBuffer)
		Write(if BufferEmpty then 1 else 0)
		Write(ShiftRegister)
		Write(BitsRemaining)
		Write(if SilenceFlag then 1 else 0)
		Write(if NeedToRun then 1 else 0)
		Write(DisableDelay)
		Write(TransferStartDelay)
	end

	const function Deserialize(Read: () -> number)
		PreviousCycle = Read()
		ReloadCycle = Read()
		Timer = Read()
		Period = Read()
		LastOutput = Read()
		SampleAddress = Read()
		SampleLength = Read()
		OutputLevel = Read()
		IrqEnabled = Read() ~= 0
		LoopFlag = Read() ~= 0
		CurrentAddress = Read()
		BytesRemaining = Read()
		ReadBuffer = Read()
		BufferEmpty = Read() ~= 0
		ShiftRegister = Read()
		BitsRemaining = Read()
		SilenceFlag = Read() ~= 0
		NeedToRun = Read() ~= 0
		DisableDelay = Read()
		TransferStartDelay = Read()
	end

	return {
		Run = Run,
		Reset = Reset,
		WriteRegister = WriteRegister,
		SetEnabled = SetEnabled,
		SetReadBuffer = SetReadBuffer,
		GetReadAddress = GetReadAddress,
		IrqPending = IrqPending,
		NeedToRun = GetNeedToRun,
		ProcessClock = ProcessClock,
		GetCyclesUntilTick = GetCyclesUntilTick,
		HasPendingDelay = HasPendingDelay,
		GetStatus = GetStatus,
		EndFrame = EndFrame,
		GetOutput = GetOutput,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewDmc
