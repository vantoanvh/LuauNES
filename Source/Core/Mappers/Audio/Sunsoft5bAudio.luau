--!optimize 2
--!native

--[[
	Sunsoft 5B expansion audio, a port of MesenCE's Sunsoft5bAudio: three square tone channels of the
	YM2149-like chip (envelope and noise are not emulated by MesenCE), ticked every other CPU cycle, the
	summed logarithmic volumes reported as changes at the tick that made them.

	Owned State
		ClockedCycle: the last CPU cycle MesenCE's per-cycle Clock has been applied for; ProcessTick: whether
		the next cycle ticks. Clocking is lazy: CatchUp runs the cycles before a register write or an audio
		block end, advancing every tick before the next step of an audible channel at once (silent channels
		are advanced arithmetically) and running the other ticks exactly.
		The int16 timers wrap like MesenCE's: a period of 0 or >= $8000 steps every tick.
]]

const Cartridge = require("@Core/Cartridge")

const Sunsoft5bChannel = 10
-- PcmMixer's weight of this channel, in int16 samples scaled to 1
const VoiceScale = 15 * 4 / 32768

export type Sunsoft5bAudio = {
	CatchUp: (CpuCycle: number) -> (),
	ShiftCycles: (Delta: number) -> (),
	WriteRegister: (Address: number, Value: number) -> (),
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- +1.5 dB twice per volume step, truncated to uint8
const VolumeLut = table.create(16, 0)
do
	local Output = 1.0
	for Index = 1, 15 do
		Output *= 1.1885022274370184377301224648922
		Output *= 1.1885022274370184377301224648922
		VolumeLut[Index + 1] = Output // 1
	end
end

const function NewSunsoft5bAudio(Cart: Cartridge.Cart): Sunsoft5bAudio
	const AddExpansionAudioDelta = Cart.AddExpansionAudioDelta

	-- Registers[1..16] hold registers $0-$F
	const Registers = table.create(16, 0)
	const Timer = { 0, 0, 0 }
	const ToneStep = { 0, 0, 0 }
	local CurrentRegister = 0
	local LastOutput = 0
	local ProcessTick = false
	-- The CPU is reset (cycle count -1) after the mapper is created and clocks from cycle 0
	local ClockedCycle = -1
	-- A register write may change the output: the next tick must run exactly
	local ExactTickPending = false

	-- The int16 value MesenCE's timer takes when reloaded from a channel's period
	const function GetReload(Channel: number): number
		const Period = Registers[Channel * 2 - 1] + Registers[Channel * 2] * 0x100
		return if Period >= 0x8000 then Period - 0x10000 else Period
	end

	const function IsAudible(Channel: number): boolean
		return Registers[8] // 2 ^ (Channel - 1) % 2 == 0 and Registers[8 + Channel] % 0x10 > 0
	end

	const function GetOutput(): number
		local Output = 0
		const Mixer = Registers[8]
		for Channel = 1, 3 do
			if Mixer // 2 ^ (Channel - 1) % 2 == 0 and ToneStep[Channel] < 0x08 then
				Output += VolumeLut[Registers[8 + Channel] % 0x10 + 1]
			end
		end
		return Output
	end

	-- MesenCE's processed tick at CPU cycle Cycle
	const function Tick(Cycle: number)
		for Channel = 1, 3 do
			const Remaining = Timer[Channel] - 1
			if Remaining <= 0 then
				Timer[Channel] = GetReload(Channel)
				ToneStep[Channel] = (ToneStep[Channel] + 1) % 0x10
			else
				Timer[Channel] = Remaining
			end
		end

		const Output = GetOutput()
		if Output ~= LastOutput then
			AddExpansionAudioDelta(Sunsoft5bChannel, Cycle, Output - LastOutput)
			LastOutput = Output
		end
	end

	-- Applies Ticks ticks to a channel whose steps are not audible
	const function AdvanceChannel(Channel: number, Ticks: number)
		const Current = Timer[Channel]
		if Current > Ticks then
			Timer[Channel] = Current - Ticks
			return
		end

		-- The first step at tick max(Current, 1), then one every Reload ticks (every tick when Reload <= 1)
		const First = math.max(Current, 1)
		const Reload = GetReload(Channel)
		const Rest = Ticks - First
		local Steps: number
		if Reload <= 1 then
			Steps = 1 + Rest
			Timer[Channel] = Reload
		else
			Steps = 1 + Rest // Reload
			Timer[Channel] = Reload - Rest % Reload
		end
		ToneStep[Channel] = (ToneStep[Channel] + Steps) % 0x10
	end

	const function CatchUp(CpuCycle: number)
		while ClockedCycle < CpuCycle do
			if not ProcessTick then
				ClockedCycle += 1
				ProcessTick = true
				continue
			end

			if not ExactTickPending then
				-- Ticks in the remaining cycles (the next one ticks), capped before an audible channel steps
				local Quiet = (CpuCycle - ClockedCycle + 1) // 2
				for Channel = 1, 3 do
					if IsAudible(Channel) and Timer[Channel] - 1 < Quiet then
						Quiet = math.max(Timer[Channel] - 1, 0)
					end
				end
				if Quiet > 0 then
					for Channel = 1, 3 do
						AdvanceChannel(Channel, Quiet)
					end
					ClockedCycle += Quiet * 2 - 1
					ProcessTick = false
					continue
				end
			end

			ExactTickPending = false
			ClockedCycle += 1
			ProcessTick = false
			Tick(ClockedCycle)
		end
	end

	-- CPU accesses happen after the mapper clock of their cycle
	const function WriteRegister(Address: number, Value: number)
		CatchUp(Cart.GetCycleCount())
		const Group = bit32.band(Address, 0xE000)
		if Group == 0xC000 then
			CurrentRegister = Value
		elseif Group == 0xE000 and CurrentRegister <= 0x0F then
			Registers[CurrentRegister + 1] = Value
			ExactTickPending = true
		end
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		for Channel = 1, 3 do
			const Height = if IsAudible(Channel) then VolumeLut[Registers[8 + Channel] % 0x10 + 1] else 0
			-- 16 steps of a period of ticks, one tick every other CPU cycle
			Report("Pulse", Cart.CpuClockRate / (32 * math.max(GetReload(Channel), 1)), 8, Height * VoiceScale, 0)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		CatchUp(Cart.GetCycleCount())
		for Channel = 1, 3 do
			Write(Timer[Channel])
		end
		for Index = 1, 16 do
			Write(Registers[Index])
		end
		for Channel = 1, 3 do
			Write(ToneStep[Channel])
		end
		Write(CurrentRegister)
		Write(LastOutput)
		Write(if ProcessTick then 1 else 0)
		Write(if ExactTickPending then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Channel = 1, 3 do
			Timer[Channel] = Read()
		end
		for Index = 1, 16 do
			Registers[Index] = Read()
		end
		for Channel = 1, 3 do
			ToneStep[Channel] = Read()
		end
		CurrentRegister = Read()
		LastOutput = Read()
		ProcessTick = Read() ~= 0
		ExactTickPending = Read() ~= 0
		ClockedCycle = Cart.GetCycleCount()
	end

	const function ShiftCycles(Delta: number)
		ClockedCycle += Delta
	end

	return {
		CatchUp = CatchUp,
		ShiftCycles = ShiftCycles,
		WriteRegister = WriteRegister,
		ReportVoices = ReportVoices,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewSunsoft5bAudio
