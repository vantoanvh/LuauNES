--!optimize 2
--!native

--[[
	One NES console: builds and wires the cartridge, bus, CPU, PPU, APU and controller ports, and runs
	frames, following MesenCE's NesConsole (load order, power-on sequence, frame loop).

	Lifecycle
		NewConsole loads the ROM and powers the console on; RunFrame runs until the PPU finishes a frame.
		A VS DualSystem game builds a second (sub) console from the same ROM before the main one, as
		MesenCE does; the main console's RunFrame runs it in step (MesenCE's RunVsSubConsole: after each
		main instruction, until it is at most 5 cycles behind and on the same frame).

	Design Notes
		The CPU is created last because it calls the PPU and APU every cycle; the other components reach
		it through the forwarding functions below, which only run once it exists.
		Idle-loop skipping is off for DualSystem consoles: a skipped loop would run past the point where
		the other console raises its IRQ.
]]

const Cartridge = require("./Cartridge")
const LoadRom = require("./RomLoader")
const ResolveMapper = require("./Mappers")
const NewBus = require("./Bus")
const NewPpu = require("./Ppu")
const NewApu = require("./Apu")
const NewAudioLog = require("./AudioLog")
const NewControlManager = require("./ControlManager")
const NewVsControlManager = require("./VsControlManager")
const NewEpsm = require("./Epsm")
const NewCpu = require("@Core/Generated/Cpu")
const Movie = require("./Movie")
const ClockRates = require("./ClockRates")
const Palette = require("./Palette")
const StateStream = require("./SaveState")

export type Options = {
	FileName: string?,
	Region: string?,
	-- Devices on port 1, port 2 and the Famicom expansion port: "None", "Controller" (ports 1-2), "Zapper",
	-- "Arkanoid", "FourScore" (port 1, port 2 empty); default two controllers. A movie sets its own.
	Ports: { string }?,
	Battery: buffer?,
	Movie: buffer?,
	-- The 8 KB Famicom Disk System BIOS (disksys.rom) for disk images; MesenCE runs zeros without it
	FdsBios: buffer?,
	-- The 256 KB StudyBox BIOS (StudyBox.bin) for StudyBox tapes; MesenCE runs zeros without it
	StudyBoxBios: buffer?,
	-- The 8 KB sample ROM of the EPSM's ADPCM-A (ymf288_adpcm_rom.bin); MesenCE plays zeros without it
	EpsmAdpcmRom: buffer?,
	-- MesenCE's game config DIP switches (VS. System: bits 0-7 for the main console, 8-15 for the sub)
	DipSwitches: number?,
	-- "Rgba" (default): 256x240 RGBA for EditableImage:WritePixelsBuffer; "Indices": MesenCE's uint16
	-- palette indices with emphasis bits (bits 0-5 palette, 6-8 emphasis), as hashed by the oracle
	ScreenFormat: string?,
}

-- The VS DualSystem's sub console as its main console exposes it
export type SubConsole = {
	-- The sub console's last completed frame
	GetScreenBuffer: () -> buffer,
	-- Like the main console's: take it every frame
	TakeAudioLog: () -> (buffer, number),
	GetPpuPosition: () -> (number, number),
}

export type Console = {
	-- Draw = false skips writing the frame's pixels (same emulation, stale screen buffer). A pending reset or
	-- power cycle (from Reset, PowerCycle or the movie) happens first.
	RunFrame: (Draw: boolean?) -> (),
	GetScreenBuffer: () -> buffer,
	-- Port 0-3: the controllers on ports 1-2, a Four Score's players 1-4, or the VS DualSystem's ports 3-4
	-- (the sub console's controllers); ignored when the port has no controller
	SetButtons: (Port: number, Mask: number) -> (),
	GetButtons: (Port: number) -> number,
	-- Presses (or releases) the buttons of Mask, keeping the others
	SetButton: (Port: number, Mask: number, Pressed: boolean) -> (),
	-- Port 0-1, or 2 for the expansion port; X 0-255, Y 0-239, nil aims off-screen
	SetZapper: (Port: number, X: number?, Y: number?, Trigger: boolean) -> (),
	-- Port 0-1, or 2 for the expansion port; Position $54-$F4 (clamped), nil keeps the paddle in place
	SetArkanoid: (Port: number, Position: number?, Button: boolean) -> (),
	TakeAudioLog: () -> (buffer, number),
	-- The EPSM's interleaved left/right int16 samples (at its native 55555 Hz) generated since the last call, and
	-- their count; none without an EPSM. They are not part of the NES audio.
	TakeEpsmSamples: () -> (buffer, number),
	-- StudyBox: the tape audio played since the last call, as mono int16 samples at
	-- Info.StudyBox.SampleRate (MesenCE mixes it after the NES audio); nil for other systems
	TakeTapeAudio: (() -> (buffer, number))?,
	-- Drops the sound of the three functions above, which the console otherwise keeps until it is taken
	DropAudio: () -> (),
	-- The sound channels as plain waveforms at the end of the last frame, for players that cannot stream
	-- samples: the APU's pulses, triangle and noise, then the MMC5, VRC6 or Sunsoft 5B channels; always the same
	-- channels in the same order. The DMC and the other expansion chips are not reported.
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	-- Press the reset button or power cycle before the next frame (MesenCE handles them between frames). A
	-- power cycle keeps the battery-backed memory, the ROM the game rewrote (flash saves) and the live input.
	Reset: () -> (),
	PowerCycle: () -> (),
	-- The battery-backed memory (save RAM and the like) to store and pass back as Options.Battery; nil when the
	-- cartridge has none
	GetBattery: () -> buffer?,
	-- The emulation state between frames, for LoadState on a console of the same ROM and options (its live
	-- input and trace hook stay); a pending reset or power cycle is part of it
	SaveState: () -> buffer,
	LoadState: (State: buffer) -> (),
	SetTraceHook: (Hook: NewCpu.TraceHook?) -> (),
	GetPpuPosition: () -> (number, number),
	Region: string,
	Info: LoadRom.RomInfo,
	-- VS DualSystem: the sub console (run by this console's RunFrame)
	Sub: SubConsole?,
	-- VS. System: coin slots 1-4 (3-4 for the DualSystem's sub console), held for 4 input polls, and the
	-- service buttons 1-2; nil for other systems
	InsertCoin: ((Slot: number) -> ())?,
	SetServiceButton: ((Index: number, Pressed: boolean) -> ())?,
}

-- One power-on of the console (rebuilt by a power cycle), with what the public console and a DualSystem's
-- main console need to run it
type Built = {
	RunFrame: (Draw: boolean?) -> (),
	GetScreenBuffer: () -> buffer,
	Control: NewControlManager.ControlManager,
	VsControl: NewVsControlManager.VsControlManager?,
	TakeAudioLog: () -> (buffer, number),
	TakeEpsmSamples: () -> (buffer, number),
	TakeTapeAudio: (() -> (buffer, number))?,
	ReportVoices: (Report: Cartridge.ReportVoice) -> (),
	SetTraceHook: (Hook: NewCpu.TraceHook?) -> (),
	GetPpuPosition: () -> (number, number),
	Region: string,
	Info: LoadRom.RomInfo,
	-- VS DualSystem: the sub console (run by this console's RunFrame)
	Sub: Built?,
	Exec: () -> (),
	GetCycleCount: () -> number,
	GetFrameCount: () -> number,
	SetDrawing: (Draw: boolean) -> (),
	SoftReset: () -> (),
	GetBattery: () -> buffer?,
	GetRomImage: () -> buffer,
	-- Between frames; Deserialize runs on a freshly built machine of the same ROM and options
	Serialize: (Writer: StateStream.Writer) -> (),
	Deserialize: (Reader: StateStream.Reader) -> (),
}

-- What a power cycle keeps from the previous machine
type Carry = {
	PollCounter: number,
	RomImage: buffer,
}

-- VsSystemType
const VsDualSystem = 5

const MovieRegions = { [0] = "Auto", "Ntsc", "Pal", "Dendy" }
const MovieDevices = { [0] = "None", "Controller", "Zapper", "Arkanoid", "FourScore" }

-- MesenCE's UpdateRegion: the configured region, else the region of the game's system
const function ResolveRegion(Requested: string?, System: string): string
	if Requested and Requested ~= "Auto" then
		return Requested
	end

	if System == "NesPal" then
		return "Pal"
	elseif System == "Dendy" then
		return "Dendy"
	end

	return "Ntsc"
end

-- SubLink: build the sub console of a DualSystem whose main console holds this link
const function BuildConsole(Rom: buffer, Options: Options, SubLink: NewVsControlManager.Link?, Carry: Carry?): Built
	const IsSub = SubLink ~= nil

	-- A movie decides the region (unless set) and the connected devices
	const PlayingMovie = if Options.Movie then Movie.Parse(Options.Movie) else nil
	local RequestedRegion = Options.Region
	local Ports = Options.Ports or { "Controller", "Controller" }

	if PlayingMovie then
		if RequestedRegion == nil or RequestedRegion == "Auto" then
			RequestedRegion = MovieRegions[PlayingMovie.Region]
		end

		Ports = { MovieDevices[PlayingMovie.Port1], MovieDevices[PlayingMovie.Port2], MovieDevices[PlayingMovie.Expansion] }
	end

	const Info = LoadRom(Rom, Options.FileName)

	if Info.Disk then
		-- MesenCE's Fds::InitMapper replaces the (empty) PRG ROM with the BIOS
		const Bios = Options.FdsBios

		if Bios and buffer.len(Bios) ~= 0x2000 then
			error("the FDS BIOS must be 8 KB")
		end

		Info.Prg = Bios or buffer.create(0x2000)
	end
	if Info.StudyBox then
		-- MesenCE's StudyBox::InitMapper replaces the PRG ROM with the BIOS
		const Bios = Options.StudyBoxBios

		if Bios and buffer.len(Bios) ~= 0x40000 then
			error("the StudyBox BIOS must be 256 KB")
		end

		Info.Prg = Bios or buffer.create(0x40000)
	end

	const Region = ResolveRegion(RequestedRegion, Info.System)
	const Mapper = ResolveMapper(Info) or error(`unsupported mapper {Info.MapperId}`)

	-- VS DualSystem: the sub console comes first (MesenCE's LoadRom); both get two controllers
	local Link = SubLink
	local Sub: Built? = nil

	if not IsSub and Info.VsType == VsDualSystem then
		const NewLink = { MainOwnsRam = true }

		Link = NewLink
		-- MesenCE's sub console loads the same battery file (only the main console saves it)
		Sub = BuildConsole(Rom, {
			FileName = Options.FileName,
			Region = Region,
			EpsmAdpcmRom = Options.EpsmAdpcmRom,
			DipSwitches = Options.DipSwitches,
			ScreenFormat = Options.ScreenFormat,
			Battery = Options.Battery,
		}, NewLink)
	end

	const IsVs = Info.System == "VsSystem"

	if IsVs and Link then
		Ports = { "Controller", "Controller" }
	end

	-- The Zapper's light sensor reads the frame being drawn as palette indices; RGBA is converted per frame
	const HasZapper = table.find(Ports, "Zapper") ~= nil
	const WantsRgba = Options.ScreenFormat ~= "Indices"

	local Cpu: NewCpu.Cpu

	const function GetCycleCount(): number
		return Cpu.GetCycleCount()
	end

	const function SetIrqSource(Source: number)
		Cpu.SetIrqSource(Source)
	end

	const function ClearIrqSource(Source: number)
		Cpu.ClearIrqSource(Source)
	end

	const function HasIrqSource(Source: number): boolean
		return Cpu.HasIrqSource(Source)
	end

	const function SetNmiFlag()
		Cpu.SetNmiFlag()
	end

	const function ClearNmiFlag()
		Cpu.ClearNmiFlag()
	end

	const function RunDmaTransfer(Page: number)
		Cpu.RunDmaTransfer(Page)
	end

	const function StartDmcTransfer()
		Cpu.StartDmcTransfer()
	end

	const function StopDmcTransfer()
		Cpu.StopDmcTransfer()
	end

	const function RequestApuClock()
		Cpu.RequestApuClock()
	end

	const function GetOpenBus(): number
		return Cpu.GetOpenBus()
	end

	const function WriteCpuBus(Address: number, Value: number)
		Cpu.WriteBus(Address, Value)
	end

	const function IsCpuWrite(): boolean
		return Cpu.IsCpuWrite()
	end

	-- True during a cartridge write that has not caught the PPU up yet (WriteCartridgeDeferred)
	local IsWriteSyncPending = false

	const function SyncPpuForWrite()
		if IsWriteSyncPending then
			IsWriteSyncPending = false
			Cpu.SyncPpu()
		end
	end

	const function SetCpuRegisters(A: number, X: number, Y: number, SP: number)
		Cpu.SetRegisters(A, X, Y, SP)
	end

	const function SetCpuIrqMask(Mask: number)
		Cpu.SetIrqMask(Mask)
	end

	const function GetInternalOpenBus(): number
		return Cpu.GetInternalOpenBus()
	end

	const function ReadOpenBus(_Address: number): number
		return Cpu.GetOpenBus()
	end

	const Bus = NewBus(0x800, ReadOpenBus)
	const InternalRam = Bus.InternalRam
	const InternalRamMask = Bus.InternalRamMask

	const function PeekInternalRam(Address: number): number
		return buffer.readu8(InternalRam, bit32.band(Address, InternalRamMask))
	end

	const function ClearInternalRam()
		buffer.fill(InternalRam, 0, 0)
	end

	const AudioLog = NewAudioLog(GetCycleCount)

	-- Bus hooks run inside the PPU; when the PPU runs batched behind the CPU, the cycle count they see is
	-- the one MesenCE's CPU had when its PPU executed the same dot
	local PpuCycleCount: () -> number = GetCycleCount

	const function GetPpuCycleCount(): number
		return PpuCycleCount()
	end

	local CycleAtPpuDot: (DotClock: number) -> number

	const function GetCycleAtPpuDot(DotClock: number): number
		return CycleAtPpuDot(DotClock)
	end

	local PpuDotsUntilA12Rises: (Rises: number) -> number

	const function GetDotsUntilA12Rises(Rises: number): number
		return PpuDotsUntilA12Rises(Rises)
	end

	local ApuAddExpansionAudioDelta: (Channel: number, CpuCycle: number, Delta: number) -> ()

	const function AddExpansionAudioDelta(Channel: number, CpuCycle: number, Delta: number)
		ApuAddExpansionAudioDelta(Channel, CpuCycle, Delta)
	end

	local VsControl: NewVsControlManager.VsControlManager? = nil

	const function GetVsPrgChrSelectBit(): number
		return if VsControl then VsControl.GetPrgChrSelectBit() else 0
	end

	const Cart = Cartridge.New(Info, Mapper, {
		GetOpenBus = GetOpenBus,
		SetIrqSource = SetIrqSource,
		ClearIrqSource = ClearIrqSource,
		HasIrqSource = HasIrqSource,
		GetCycleCount = GetCycleCount,
		GetPpuCycleCount = GetPpuCycleCount,
		GetCycleAtPpuDot = GetCycleAtPpuDot,
		GetDotsUntilA12Rises = GetDotsUntilA12Rises,
		AddExpansionAudioDelta = AddExpansionAudioDelta,
		CpuClockRate = ClockRates[Region],
		Region = Region,
		WriteCpuBus = WriteCpuBus,
		PeekInternalRam = PeekInternalRam,
		IsCpuWrite = IsCpuWrite,
		SetCpuRegisters = SetCpuRegisters,
		SyncPpuForWrite = SyncPpuForWrite,
		SetCpuIrqMask = SetCpuIrqMask,
		ClearInternalRam = ClearInternalRam,
		Battery = Options.Battery,
		DipSwitches = Options.DipSwitches or 0,
		IsVsSubConsole = IsSub,
		GetVsPrgChrSelectBit = GetVsPrgChrSelectBit,
	})
	-- MesenCE's PPU asks the mapper (its own view of the system)
	const PpuModel = if Cart.System == "VsSystem" then Info.VsPpuModel else 0

	-- Mappers watching the PPU bus run batched if they predict their IRQs, else in step with every CPU half cycle
	const WatchesPpuBus = Cart.VramAddressChange ~= nil or Cart.Hooks.ReadVram ~= nil
	const PpuLockstep = WatchesPpuBus and Cart.Hooks.GetDotsUntilIrq == nil

	-- The EPSM (MesenCE's BaseMapper creates it for NES 2.0 headers marking one)
	local Epsm: NewEpsm.Epsm? = nil

	if Info.HasEpsm then
		Epsm = NewEpsm({
			CpuClockRate = ClockRates[Region],
			AdpcmRom = Options.EpsmAdpcmRom,
			GetCycleCount = GetCycleCount,
			SetIrqSource = SetIrqSource,
			ClearIrqSource = ClearIrqSource,
			RequestClock = RequestApuClock,
		})
	end

	local Control: NewControlManager.ControlManager
	local PpuDetectLight: (X: number, Y: number) -> boolean

	const function DetectLight(X: number, Y: number): boolean
		return PpuDetectLight(X, Y)
	end

	if IsVs then
		const Vs = NewVsControlManager({
			Ports = Ports,
			GetCycleCount = GetCycleCount,
			GetOpenBus = GetOpenBus,
			DetectLight = DetectLight,
			WriteEpsm = if Epsm then Epsm.WriteControl else nil,
			VsType = Cart.VsType,
			InputType = Info.InputType,
			DipSwitches = Options.DipSwitches or 0,
			IsSubConsole = IsSub,
			Link = Link,
		})

		if Link then
			Vs.Connect({
				Cart = Cart,
				SetIrqSource = SetIrqSource,
				ClearIrqSource = ClearIrqSource,
				GetPolledButtons = Vs.GetPolledButtons,
				GetInputs = Vs.GetInputs,
			})
		end

		VsControl = Vs
		Control = Vs
	else
		Control = NewControlManager({
			Ports = Ports,
			GetCycleCount = GetCycleCount,
			GetOpenBus = GetOpenBus,
			DetectLight = DetectLight,
			WriteEpsm = if Epsm then Epsm.WriteControl else nil,
		})
	end

	Control.PlayMovie(PlayingMovie)

	local FrameCount = 0

	const function FrameDone()
		FrameCount += 1
		Cpu.StopFrame()
	end

	const Ppu = NewPpu({
		Region = Region,
		PpuModel = PpuModel,
		Cart = Cart,
		EverySync = PpuLockstep,
		OutputRgba = WantsRgba and not HasZapper,
		SetNmiFlag = SetNmiFlag,
		ClearNmiFlag = ClearNmiFlag,
		RunDmaTransfer = RunDmaTransfer,
		PollInput = Control.Poll,
		FrameDone = FrameDone,
		NsfMode = Info.Nsf ~= nil,
	})

	PpuDotsUntilA12Rises = Ppu.GetDotsUntilA12Rises
	PpuDetectLight = Ppu.DetectLight

	const Apu = NewApu({
		Region = Region,
		AddDelta = AudioLog.AddDelta,
		EndAudioBlock = AudioLog.EndBlock,
		SetIrqSource = SetIrqSource,
		ClearIrqSource = ClearIrqSource,
		HasIrqSource = HasIrqSource,
		GetCycleCount = GetCycleCount,
		RequestClock = RequestApuClock,
		StartDmcTransfer = StartDmcTransfer,
		StopDmcTransfer = StopDmcTransfer,
		GetOpenBus = GetOpenBus,
		GetInternalOpenBus = GetInternalOpenBus,
		CatchUpExpansionAudio = Cart.Hooks.CatchUpAudio,
	})

	ApuAddExpansionAudioDelta = Apu.AddExpansionAudioDeltaAt

	-- The EPSM's timers need the CPU's per-cycle step on the cycles they expire, which the APU's schedule provides
	local ApuClock = Apu.Clock

	if Epsm then
		const EpsmClock = Epsm.Clock
		const NextApuClock = Apu.Clock

		const function ClockApuAndEpsm(CpuCycle: number): number
			return math.min(EpsmClock(CpuCycle), NextApuClock(CpuCycle))
		end

		ApuClock = ClockApuAndEpsm
	end

	const HasPendingWrites = Control.HasPendingWrites
	const ProcessWrites = Control.ProcessWrites

	-- Queued $4016 writes reach the controllers on a later cycle; they reload from the buttons the PPU's
	-- input poll sets, so the PPU is caught up first. Returns whether a write is still pending.
	const function ProcessControlWrites(): boolean
		Cpu.SyncPpu()
		ProcessWrites()

		return HasPendingWrites()
	end

	-- Mapper registers can switch CHR banks or depend on PPU timing; plain PRG/CHR access cannot. Reads go
	-- through the CPU's handlers when the mapper hooks them; only register reads sync the PPU (below).
	const CartWritesNeedSync = Cart.Hooks.WriteRam ~= nil or Cart.Hooks.WriteRegister ~= nil

	local ResetOnCrash: () -> ()

	Cpu = NewCpu({
		ReadHandlers = Bus.ReadHandlers,
		WriteHandlers = Bus.WriteHandlers,
		InternalRam = Bus.InternalRam,
		InternalRamMask = Bus.InternalRamMask,
		CartMemory = Cart.Memory,
		PrgReadable = Cart.PrgReadable,
		PrgDirect = Cart.PrgDirect,
		GetJoypadOpenBusMask = Control.GetJoypadOpenBusMask,
		RunPpu = Ppu.Run,
		GetNextPpuSync = Ppu.GetNextSync,
		WriteOamRun = Ppu.WriteOamRun,
		PpuSyncAtCycleStart = PpuLockstep,
		LogWriteCycles = WatchesPpuBus and not PpuLockstep,
		ApuClock = ApuClock,
		MapperClock = Cart.CpuClock,
		ProcessControlWrites = ProcessControlWrites,
		GetDmcReadAddress = Apu.GetDmcReadAddress,
		SetDmcReadBuffer = Apu.SetDmcReadBuffer,
		IsVerticalBlankSet = Ppu.IsVerticalBlankSet,
		IsCartReadPlain = Cart.Hooks.IsReadPlain,
		-- MesenCE resets the console when an NSF crashes the CPU
		OnCrash = if Info.Nsf then function()
			ResetOnCrash()
		end else nil,
	})

	-- Called on every PPU read by some mappers: connected directly once the PPU exists
	Cart.GetPpuDotClock = Ppu.GetBusDotRunTo
	Cart.GetPpuFrameCycle = Ppu.GetFrameCycle
	Cart.SyncPpu = Cpu.SyncPpu

	const function GetCycleCountAtAnyDot(_DotClock: number): number
		return GetCycleCount()
	end

	CycleAtPpuDot = GetCycleCountAtAnyDot

	if WatchesPpuBus and not PpuLockstep then
		const AttributeCycle = Cpu.AttributeCycle
		const GetBusDotRunTo = Ppu.GetBusDotRunTo

		const function GetAttributedCycleCount(): number
			return AttributeCycle(GetBusDotRunTo())
		end

		PpuCycleCount = GetAttributedCycleCount
		CycleAtPpuDot = AttributeCycle
	end

	if const InitMapper = Cart.Hooks.Init then
		InitMapper()
	end

	-- Accesses that observe or change PPU-side state catch the PPU up first
	const SyncPpu = Cpu.SyncPpu
	const PpuReadRegister = Ppu.ReadRegister
	const PpuWriteRegister = Ppu.WriteRegister
	const ControlRead = Control.Read
	const ControlWrite = Control.Write
	const CartRead = Cart.Read
	const CartWrite = Cart.Write

	const function ReadPpuRegister(Address: number): number
		SyncPpu()

		return PpuReadRegister(Address)
	end

	const function WritePpuRegister(Address: number, Value: number)
		SyncPpu()
		PpuWriteRegister(Address, Value)
	end

	-- With the PPU batched behind a predicting mapper, accesses that change the PPU setup or the mapper's
	-- IRQ state move the next possible IRQ: the sync point is recomputed after them
	const ResetPpuSync = Cpu.ResetPpuSync

	const function ReadPpuRegisterResync(Address: number): number
		SyncPpu()

		const Value = PpuReadRegister(Address)

		if Address % 0x8 == 7 then
			ResetPpuSync()
		end

		return Value
	end

	const function WritePpuRegisterResync(Address: number, Value: number)
		SyncPpu()
		PpuWriteRegister(Address, Value)
		ResetPpuSync()
	end

	const function ReadController(Address: number): number
		SyncPpu()

		return ControlRead(Address)
	end

	const function WriteController(Address: number, Value: number)
		SyncPpu()
		ControlWrite(Address, Value)
		Cpu.SetControlPending()
	end

	-- Register reads observe state the PPU may change (MesenCE's PPU is always caught up)
	if const MapperReadRegister = Cart.Hooks.ReadRegister then
		const function ReadRegisterSynced(Address: number): number
			SyncPpu()

			return MapperReadRegister(Address)
		end

		Cart.Hooks.ReadRegister = ReadRegisterSynced
	end

	const PpuBatchedWithHooks = WatchesPpuBus and not PpuLockstep

	const function WriteCartridgeSynced(Address: number, Value: number)
		SyncPpu()
		CartWrite(Address, Value)
	end

	const function WriteCartridgeResync(Address: number, Value: number)
		SyncPpu()
		CartWrite(Address, Value)
		ResetPpuSync()
	end

	-- Most cartridge writes (PRG banks, RAM) change nothing the PPU sees: it is only caught up before one
	-- that does
	const function WriteCartridgeDeferred(Address: number, Value: number)
		IsWriteSyncPending = true
		CartWrite(Address, Value)

		if IsWriteSyncPending then
			IsWriteSyncPending = false
		elseif PpuBatchedWithHooks then
			ResetPpuSync()
		end
	end

	const ReadCartridge = CartRead
	const DefersWriteSync = if WatchesPpuBus then PpuBatchedWithHooks and Cart.Hooks.DefersWriteSync == true else CartWritesNeedSync
	const WriteCartridge = if DefersWriteSync
		then WriteCartridgeDeferred
		elseif PpuBatchedWithHooks then WriteCartridgeResync
		elseif CartWritesNeedSync then WriteCartridgeSynced
		else CartWrite
	const ReadPpu = if PpuBatchedWithHooks then ReadPpuRegisterResync else ReadPpuRegister
	const WritePpu = if PpuBatchedWithHooks then WritePpuRegisterResync else WritePpuRegister

	-- Mappers that snoop PPU register writes (MMC5) see $2000-$2007 after the PPU
	const MapperWritePpuRegister = Cart.Hooks.WritePpuRegister

	const function WritePpuRegisterSnooped(Address: number, Value: number)
		WritePpu(Address, Value)

		const Snoop = MapperWritePpuRegister :: (number, number) -> ()

		Snoop(Address, Value)
	end

	-- I/O registration (MesenCE order: APU channels, PPU, APU status, controllers, cartridge)
	if Epsm then
		Bus.RegisterWrite(0x401C, 0x401F, Epsm.WriteRegister)
	end

	Bus.RegisterWrite(0x4000, 0x4003, Apu.WriteSquare1)
	Bus.RegisterWrite(0x4004, 0x4007, Apu.WriteSquare2)
	Bus.RegisterWrite(0x4017, 0x4017, Apu.WriteFrameCounter)
	Bus.RegisterWrite(0x4008, 0x400B, Apu.WriteTriangle)
	Bus.RegisterWrite(0x400C, 0x400F, Apu.WriteNoise)
	Bus.RegisterWrite(0x4010, 0x4013, Apu.WriteDmc)
	Bus.RegisterRead(0x2000, 0x3FFF, ReadPpu)
	Bus.RegisterWrite(0x2000, 0x3FFF, WritePpu)

	if MapperWritePpuRegister then
		Bus.RegisterWrite(0x2000, 0x2007, WritePpuRegisterSnooped)
	end

	Bus.RegisterWrite(0x4014, 0x4014, PpuWriteRegister)
	Bus.RegisterRead(0x4015, 0x4015, Apu.ReadStatus)
	Bus.RegisterRead(0x4018, 0x401A, Apu.ReadStatus)
	Bus.RegisterWrite(0x4015, 0x4015, Apu.WriteStatus)
	Bus.RegisterRead(0x4016, 0x4017, ReadController)
	Bus.RegisterWrite(0x4016, 0x4016, WriteController)
	-- The VS. System's control manager owns $4020-$5FFF (MesenCE's mapper keeps $6000-$FFFF)
	if VsControl then
		const ReadExpansion = VsControl.ReadExpansion
		const WriteExpansion = VsControl.WriteExpansion

		const function WriteVsExpansion(Address: number, Value: number)
			SyncPpu()
			WriteExpansion(Address, Value)
			Cpu.SetControlPending()
		end

		Bus.RegisterRead(0x4020, 0x5FFF, ReadExpansion)
		Bus.RegisterWrite(0x4020, 0x5FFF, WriteVsExpansion)
	end

	const CartStart = if Cart.System == "VsSystem" then 0x6000 else 0x4020

	Bus.RegisterRead(CartStart, 0xFFFF, ReadCartridge)
	Bus.RegisterWrite(CartStart, 0xFFFF, WriteCartridge)

	for _, Address in Cart.ExtraReadAddresses do
		Bus.RegisterRead(Address, Address, ReadCartridge)
	end

	Cpu.SetMasterClockDivider(Region)

	-- Power on (MesenCE's LoadRom reset sequence)
	const ResetMapper = Cart.Hooks.Reset
	const AfterResetPowerOn = Cart.Hooks.AfterResetPowerOn

	AudioLog.ResetMixer()
	Ppu.Reset(false)
	Apu.Reset(false)

	if ResetMapper then
		ResetMapper(false)
	end

	if VsControl then
		VsControl.Reset()
	end

	Cpu.Reset(false, Region)

	if AfterResetPowerOn then
		AfterResetPowerOn()
	end

	-- Power cycle: MesenCE copies the ROM the game rewrote (flash saves) into the new console after its power-on
	-- sequence, and keeps counting polls
	if Carry then
		if buffer.len(Carry.RomImage) == Cart.PrgSize + Cart.ChrRomSize then
			buffer.copy(Cart.Memory, Cart.PrgRomBase, Carry.RomImage)
		end

		Control.SetPollCounter(Carry.PollCounter)
	end

	-- The power-on poll (movie row 0); MesenCE's emulator only polls its main console (after a power cycle the
	-- caller polls, once the live input is back)
	if not IsSub and not Carry then
		Control.Poll()
	end

	const IsDualSystem = Link ~= nil

	if IsDualSystem then
		Cpu.StopFrame()
	end

	const function TakeNoEpsmSamples(): (buffer, number)
		return buffer.create(0), 0
	end

	const MapperEndFrame = Cart.Hooks.EndFrame
	const CpuExec = Cpu.Exec
	const ApuEndFrame = Apu.EndFrame
	const SetDrawing = Ppu.SetDrawing
	-- The frame counts when the running frame started
	local FrameAtStart = 0
	local PpuFrameAtStart = 0

	const function RunFrame(Draw: boolean?)
		const Frame = FrameCount
		FrameAtStart = Frame
		PpuFrameAtStart = Ppu.GetFrameCount()
		-- The Zapper needs every frame drawn
		const Drawing = Draw ~= false or HasZapper

		SetDrawing(Drawing)

		if Sub then
			const SubExec = Sub.Exec
			const GetSubCycleCount = Sub.GetCycleCount
			const GetSubFrameCount = Sub.GetFrameCount

			Sub.SetDrawing(Drawing)

			while Frame == FrameCount do
				CpuExec()
				-- MesenCE's RunVsSubConsole
				while GetCycleCount() - GetSubCycleCount() > 5 or FrameCount > GetSubFrameCount() do
					SubExec()
				end
			end
		else
			while Frame == FrameCount do
				Cpu.RunFrame()
			end
		end

		if MapperEndFrame then
			MapperEndFrame()
		end

		ApuEndFrame()
	end

	const function GetFrameCount(): number
		return FrameCount
	end

	-- MesenCE's NesConsole::Reset, between frames (where MesenCE's PPU has caught up with the CPU)
	const function SoftReset()
		Cpu.CatchUpPpu()

		const CycleBeforeReset = GetCycleCount()
		const CatchUpAudio = Cart.Hooks.CatchUpAudio
		const ShiftCycles = Cart.Hooks.ShiftCycles

		if CatchUpAudio then
			CatchUpAudio(CycleBeforeReset)
		end

		if ResetMapper then
			ResetMapper(true)
		end

		Ppu.Reset(true)
		Apu.Reset(true)

		-- The CPU's cycle count restarts at -1
		if ShiftCycles then
			ShiftCycles(-1 - CycleBeforeReset)
		end

		Cpu.Reset(true, Region)

		if VsControl then
			VsControl.Reset()
		end

		AudioLog.ResetMixer()

		if Sub then
			Sub.SoftReset()
		end

		if AfterResetPowerOn then
			AfterResetPowerOn()
		end

		if Epsm then
			Epsm.Reset(CycleBeforeReset)
		end
	end

	const function CrashReset()
		SoftReset()
		Control.Poll()
		-- MesenCE's frame ends once the PPU's frame count is not the one it started with; the reset sets it to 1
		FrameCount = if PpuFrameAtStart == 1 then FrameAtStart else FrameAtStart + 1
		Cpu.StopFrame()
	end
	ResetOnCrash = CrashReset

	-- The PRG and CHR ROM as the game left them (flash mappers rewrite them)
	const function GetRomImage(): buffer
		const Image = buffer.create(Cart.PrgSize + Cart.ChrRomSize)
		buffer.copy(Image, 0, Cart.Memory, Cart.PrgRomBase, buffer.len(Image))
		return Image
	end

	const CartGetBattery = Cart.GetBattery

	const function GetBattery(): buffer?
		if VsControl then
			VsControl.FlushSharedRam()
		end

		return CartGetBattery()
	end

	-- The PPU and lazily clocked expansion audio catch up first (as MesenCE's always are); the sub console
	-- follows its main console
	const function Serialize(Writer: StateStream.Writer)
		const Write = Writer.Write

		Cpu.CatchUpPpu()

		if const CatchUpAudio = Cart.Hooks.CatchUpAudio then
			CatchUpAudio(GetCycleCount())
		end

		Writer.WriteBlock(InternalRam, 0, buffer.len(InternalRam))
		Cpu.Serialize(Write)
		Ppu.Serialize(Writer)
		Apu.Serialize(Writer)
		AudioLog.Serialize(Write)
		Cart.Serialize(Writer)
		Control.Serialize(Write)

		if Epsm then
			Epsm.Serialize(Write)
		end

		Write(FrameCount)

		if Sub and Link then
			Write(if Link.MainOwnsRam then 1 else 0)
			Sub.Serialize(Writer)
		end
	end

	const function Deserialize(Reader: StateStream.Reader)
		const Read = Reader.Read

		Reader.ReadBlock(InternalRam, 0, buffer.len(InternalRam))
		Cpu.Deserialize(Read)
		Ppu.Deserialize(Reader)
		Apu.Deserialize(Reader)
		AudioLog.Deserialize(Read)
		Cart.Deserialize(Reader)
		Control.Deserialize(Read)

		if Epsm then
			Epsm.Deserialize(Read)
		end

		FrameCount = Read()

		if Sub and Link then
			Link.MainOwnsRam = Read() ~= 0
			Sub.Deserialize(Reader)
		end
	end

	const PpuGetScreenBuffer = Ppu.GetScreenBuffer
	local GetScreenBuffer = PpuGetScreenBuffer

	if HasZapper and WantsRgba then
		const RgbaTable = Palette.BuildRgbaTable()
		const RgbaScreen = buffer.create(256 * 240 * 4)

		const function GetRgbaScreenBuffer(): buffer
			const Indices = PpuGetScreenBuffer()
			for Pixel = 0, 256 * 240 - 1 do
				buffer.writeu32(RgbaScreen, Pixel * 4, buffer.readu32(RgbaTable, buffer.readu16(Indices, Pixel * 2) * 4))
			end
			return RgbaScreen
		end

		GetScreenBuffer = GetRgbaScreenBuffer
	end

	const ReportExpansionVoices = Cart.Hooks.ReportVoices

	const function ReportVoices(Report: Cartridge.ReportVoice)
		Apu.ReportVoices(Report)

		if ReportExpansionVoices then
			ReportExpansionVoices(Report)
		end
	end

	return {
		RunFrame = RunFrame,
		GetScreenBuffer = GetScreenBuffer,
		Control = Control,
		VsControl = VsControl,
		TakeAudioLog = AudioLog.Take,
		TakeEpsmSamples = if Epsm then Epsm.TakeSamples else TakeNoEpsmSamples,
		TakeTapeAudio = Cart.Hooks.TakeTapeAudio,
		ReportVoices = ReportVoices,
		SetTraceHook = Cpu.SetTraceHook,
		GetPpuPosition = Ppu.GetPosition,
		Region = Region,
		Info = Info,
		Sub = Sub,
		Exec = CpuExec,
		GetCycleCount = GetCycleCount,
		GetFrameCount = GetFrameCount,
		SetDrawing = SetDrawing,
		SoftReset = SoftReset,
		GetBattery = GetBattery,
		GetRomImage = GetRomImage,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

-- The public console: runs the current machine, applies system actions (reset, power cycle) before the next
-- frame, and rebuilds the machine on a power cycle with the battery, rewritten ROM, poll count and live input
const function NewConsole(Rom: buffer, Options: Options): Console
	local Machine = BuildConsole(Rom, Options, nil, nil)
	local PendingActions = 0
	local TraceHook: NewCpu.TraceHook? = nil

	-- The last live input set per port, replayed into a rebuilt machine (power cycle, state load). Zapper ports
	-- 0-2 hold X and Y -1 when aimed off-screen; Arkanoid ports 0-2 hold position -1 when kept in place.
	const LiveButtons = { [0] = 0, 0, 0, 0 }
	const ZapperSet = { [0] = false, false, false }
	const ZapperX = { [0] = -1, -1, -1 }
	const ZapperY = { [0] = -1, -1, -1 }
	const ZapperTrigger = { [0] = false, false, false }
	const ArkanoidSet = { [0] = false, false, false }
	const ArkanoidPosition = { [0] = -1, -1, -1 }
	const ArkanoidButton = { [0] = false, false, false }

	const function SetButtons(Port: number, Mask: number)
		if Port >= 0 and Port <= 3 then
			LiveButtons[Port] = Mask
		end
		Machine.Control.SetButtons(Port, Mask)
	end

	const function GetButtons(Port: number): number
		return Machine.Control.GetButtons(Port)
	end

	const function SetButton(Port: number, Mask: number, Pressed: boolean)
		const Buttons = GetButtons(Port)
		SetButtons(Port, if Pressed then bit32.bor(Buttons, Mask) else bit32.band(Buttons, bit32.bnot(Mask)))
	end

	const function SetZapper(Port: number, X: number?, Y: number?, Trigger: boolean)
		if Port >= 0 and Port <= 2 then
			ZapperSet[Port] = true
			ZapperX[Port] = X or -1
			ZapperY[Port] = Y or -1
			ZapperTrigger[Port] = Trigger
		end
		Machine.Control.SetZapper(Port, X, Y, Trigger)
	end

	const function SetArkanoid(Port: number, Position: number?, Button: boolean)
		if Port >= 0 and Port <= 2 then
			ArkanoidSet[Port] = true
			ArkanoidPosition[Port] = Position or -1
			ArkanoidButton[Port] = Button
		end
		Machine.Control.SetArkanoid(Port, Position, Button)
	end

	-- Switches to a rebuilt machine, giving it the live input and trace hook
	const function AdoptMachine(Rebuilt: Built)
		const Control = Rebuilt.Control

		for Port = 0, 3 do
			Control.SetButtons(Port, LiveButtons[Port])
		end

		for Port = 0, 2 do
			if ZapperSet[Port] then
				const X = ZapperX[Port]
				const Y = ZapperY[Port]
				Control.SetZapper(Port, if X >= 0 then X else nil, if Y >= 0 then Y else nil, ZapperTrigger[Port])
			end
			if ArkanoidSet[Port] then
				const Position = ArkanoidPosition[Port]
				Control.SetArkanoid(Port, if Position >= 0 then Position else nil, ArkanoidButton[Port])
			end
		end

		Rebuilt.SetTraceHook(TraceHook)
		Machine = Rebuilt
	end

	-- MesenCE's Emulator::Reset and PowerCycle (ReloadRom), each followed by an input poll
	const function ApplySystemActions()
		const Actions = PendingActions
		PendingActions = 0

		if bit32.btest(Actions, Movie.SystemReset) then
			Machine.SoftReset()
			Machine.Control.Poll()
		elseif bit32.btest(Actions, Movie.SystemPower) then
			const Previous = Machine
			const Rebuilt = table.clone(Options)
			Rebuilt.Battery = Previous.GetBattery()

			AdoptMachine(BuildConsole(Rom, Rebuilt, nil, {
				PollCounter = Previous.Control.GetPollCounter(),
				RomImage = Previous.GetRomImage(),
			}))
			Machine.Control.Poll()
		end
	end

	const function RunFrame(Draw: boolean?)
		if PendingActions ~= 0 then
			ApplySystemActions()
		end

		Machine.RunFrame(Draw)
		-- The movie's system bits of the frame's last poll
		PendingActions = Machine.Control.GetSystemActions()
	end

	const function Reset()
		PendingActions = Movie.SystemReset
	end

	const function PowerCycle()
		PendingActions = Movie.SystemPower
	end

	const function GetScreenBuffer(): buffer
		return Machine.GetScreenBuffer()
	end

	const function TakeAudioLog(): (buffer, number)
		return Machine.TakeAudioLog()
	end

	const function TakeEpsmSamples(): (buffer, number)
		return Machine.TakeEpsmSamples()
	end

	const function ReportVoices(Report: Cartridge.ReportVoice)
		Machine.ReportVoices(Report)
	end

	const function GetBattery(): buffer?
		return Machine.GetBattery()
	end

	const function SaveState(): buffer
		const Writer = StateStream.NewWriter()
		Writer.Write(PendingActions)
		Machine.Serialize(Writer)
		return Writer.Finish()
	end

	const function LoadState(State: buffer)
		const Reader = StateStream.NewReader(State)
		const Loaded = BuildConsole(Rom, Options, nil, nil)
		PendingActions = Reader.Read()
		Loaded.Deserialize(Reader)
		Reader.Finish()
		AdoptMachine(Loaded)
	end

	const function SetTraceHook(Hook: NewCpu.TraceHook?)
		TraceHook = Hook
		Machine.SetTraceHook(Hook)
	end

	const function GetPpuPosition(): (number, number)
		return Machine.GetPpuPosition()
	end

	local TakeTapeAudio: (() -> (buffer, number))? = nil

	if Machine.TakeTapeAudio then
		const function TakeMachineTapeAudio(): (buffer, number)
			return (Machine.TakeTapeAudio :: () -> (buffer, number))()
		end

		TakeTapeAudio = TakeMachineTapeAudio
	end

	const function DropAudio()
		TakeAudioLog()
		TakeEpsmSamples()

		if TakeTapeAudio then
			TakeTapeAudio()
		end
	end

	local Sub: SubConsole? = nil

	if Machine.Sub then
		const function CurrentSub(): Built
			return Machine.Sub :: Built
		end

		const function GetSubScreenBuffer(): buffer
			return CurrentSub().GetScreenBuffer()
		end

		const function TakeSubAudioLog(): (buffer, number)
			return CurrentSub().TakeAudioLog()
		end

		const function GetSubPpuPosition(): (number, number)
			return CurrentSub().GetPpuPosition()
		end

		Sub = {
			GetScreenBuffer = GetSubScreenBuffer,
			TakeAudioLog = TakeSubAudioLog,
			GetPpuPosition = GetSubPpuPosition,
		}
	end

	local InsertCoin: ((Slot: number) -> ())? = nil
	local SetServiceButton: ((Index: number, Pressed: boolean) -> ())? = nil

	if Machine.VsControl then
		const function CurrentVsControl(): NewVsControlManager.VsControlManager
			return Machine.VsControl :: NewVsControlManager.VsControlManager
		end

		const function InsertMachineCoin(Slot: number)
			CurrentVsControl().InsertCoin(Slot)
		end

		const function SetMachineServiceButton(Index: number, Pressed: boolean)
			CurrentVsControl().SetServiceButton(Index, Pressed)
		end

		InsertCoin = InsertMachineCoin
		SetServiceButton = SetMachineServiceButton
	end

	return {
		RunFrame = RunFrame,
		GetScreenBuffer = GetScreenBuffer,
		SetButtons = SetButtons,
		GetButtons = GetButtons,
		SetButton = SetButton,
		SetZapper = SetZapper,
		SetArkanoid = SetArkanoid,
		TakeAudioLog = TakeAudioLog,
		TakeEpsmSamples = TakeEpsmSamples,
		TakeTapeAudio = TakeTapeAudio,
		DropAudio = DropAudio,
		ReportVoices = ReportVoices,
		Reset = Reset,
		PowerCycle = PowerCycle,
		GetBattery = GetBattery,
		SaveState = SaveState,
		LoadState = LoadState,
		SetTraceHook = SetTraceHook,
		GetPpuPosition = GetPpuPosition,
		Region = Machine.Region,
		Info = Machine.Info,
		Sub = Sub,
		InsertCoin = InsertCoin,
		SetServiceButton = SetServiceButton,
	}
end

return NewConsole
