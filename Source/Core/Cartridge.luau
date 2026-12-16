--!optimize 2
--!native

--[[
	Cartridge memory and mapper framework, a port of MesenCE's BaseMapper: PRG/CHR page tables at
	256-byte granularity, memory types, nametables, register address ranges and bus conflicts.
	A mapper module supplies Configure(Info) -> Config and Create(Cart) -> Hooks (see Mappers/init).

	Owned State
		Memory: one buffer holding every cartridge memory region, laid out as
			PRG ROM | CHR ROM | CHR RAM | work RAM | save RAM | mapper RAM | nametable RAM.
		PrgPage/ChrPage: base offset of the memory mapped at each 256-byte page, or -1.
		PrgReadable/PrgWritable/ChrReadable/ChrWritable: the base when the page allows that access, or -1.
		PrgSlot*/ChrSlot*: the memory type, region offset and access of each page, as MesenCE tracks them
			for save states (RestorePrgChrState).

	Design Notes
		MesenCE's SetCpuMemoryMapping/SetPpuMemoryMapping "offset" overload clears the access of the
		first pages (index i instead of firstSlot + i) when mapping an empty source or no access; this is
		reproduced because it is observable through mapper reads at $4020-$5FFF.
]]

const RomLoader = require("./RomLoader")
const SaveState = require("./SaveState")

const Cartridge = {
	-- PrgMemoryType
	PrgRom = 0,
	SaveRam = 1,
	WorkRam = 2,
	PrgMapperRam = 3,

	-- ChrMemoryType
	ChrDefault = 0,
	ChrRom = 1,
	ChrRam = 2,
	NametableRam = 3,
	ChrMapperRam = 4,

	-- MemoryAccessType
	NoAccess = 0,
	Read = 1,
	Write = 2,
	ReadWrite = 3,

	-- MirroringType
	Horizontal = 0,
	Vertical = 1,
	ScreenAOnly = 2,
	ScreenBOnly = 3,
	FourScreens = 4,

	-- MemoryOperation for register ranges
	RegisterRead = 1,
	RegisterWrite = 2,
	RegisterAny = 3,
}

const NametableSize = 0x400
-- Save states keep the changed ROM in pages of this size
const RomPageSize = 0x100

-- A battery-backed part of a memory buffer (Cart.Memory, or an EEPROM's)
export type BatteryRegion = {
	Source: buffer,
	Base: number,
	Size: number,
	-- A flash-programmed ROM region: MesenCE writes its patch file only while the region differs from the
	-- original, so the earlier battery's part stays as long as the region equals Original
	Original: buffer?,
}

export type Config = {
	PrgPageSize: number,
	ChrPageSize: number,
	ChrRamPageSize: number?,
	SaveRamSize: number?,
	SaveRamPageSize: number?,
	WorkRamSize: number?,
	WorkRamPageSize: number?,
	ChrRamSize: number?,
	MapperRamSize: number?,
	NametableCount: number?,
	ForceChrBattery: boolean?,
	ForceSaveRamSize: boolean?,
	ForceWorkRamSize: boolean?,
	RegisterStart: number?,
	RegisterEnd: number?,
	AllowRegisterRead: boolean?,
	HasBusConflicts: boolean?,
	InternalRamSize: number?,
	DipSwitchCount: number?,
	-- The mapper's own view of the game system and VS type (MesenCE's mapper-side RomInfo copy, which
	-- mapper 99 changes for iNES images); the loader's values otherwise
	System: string?,
	VsType: number?,
	-- The VRAM address hook only acts on changes of A12 (address bit 12)
	VramHookA12Only: boolean?,
	-- Bytes of mapper-owned memory (MesenCE's raw mapper buffers, e.g. MMC5's fill nametable) at ScratchBase
	ScratchSize: number?,
	-- The mapper keeps its battery-backed memory itself (the FDS disk): it loads Cart.Battery and provides
	-- the SaveBattery hook, in place of the battery regions
	HandlesBattery: boolean?,
	-- CPU addresses below $4020 whose reads go to the mapper's ReadRam (MesenCE's RegisterReadHandler)
	ExtraReadAddresses: { number }?,
}

-- One sound channel as a plain waveform, for players that cannot stream samples
export type ReportVoice = (
	-- "Pulse", "Triangle", "Saw", or the noise of the long or short shift register: "LongNoise", "ShortNoise"
	Waveform: string,
	-- Waveform cycles per second; for noise, steps of the shift register
	Frequency: number,
	-- Pulse: the high part of a cycle in sixteenths, 1-8 (wider pulses sound like 16 - Width); otherwise 0
	Width: number,
	-- The wave's height from its lowest to its highest point, where 2 is the full sample range; 0: silent
	Level: number,
	-- Changes when the waveform restarts from its beginning
	Restarts: number
) -> ()

export type Hooks = {
	Init: (() -> ())?,
	Reset: ((SoftReset: boolean) -> ())?,
	AfterResetPowerOn: (() -> ())?,
	WriteRegister: ((Address: number, Value: number) -> ())?,
	ReadRegister: ((Address: number) -> number)?,
	ReadRam: ((Address: number) -> number)?,
	WriteRam: ((Address: number, Value: number) -> ())?,
	CpuClock: (() -> ())?,
	VramAddressChange: ((Address: number) -> ())?,
	ReadVram: ((Address: number, OperationType: number) -> number)?,
	-- With ReadVram: the PPU is about to run whole fetch groups (background tiles or sprites) with NametableReads
	-- reads of tile indices, the first one of FirstAddress at the bus dot clock FirstDotClock. Returns the page
	-- table of the pattern tables when the reads are plain (nametables through ChrReadable); nil makes the PPU
	-- read one by one.
	GetFetchPages: ((NametableReads: number, FirstAddress: number, FirstDotClock: number) -> { number }?)?,
	-- Applies the effects of those reads, ending with a pattern read of LastAddress at LastDotClock
	FinishFetches: ((NametableReads: number, LastAddress: number, LastDotClock: number) -> ())?,
	WriteVram: ((Address: number, Value: number) -> ())?,
	-- Called after CPU writes to $2000-$2007 (not their mirrors) reach the PPU; without CpuClock, not after the
	-- $2004 writes of OAM DMA
	WritePpuRegister: ((Address: number, Value: number) -> ())?,
	-- With a ReadRam or ReadRegister hook: whether reading an address >= $6000 is a plain mapped read (no
	-- side effect, the mapped byte), which lets idle loops there be skipped
	IsReadPlain: ((Address: number) -> boolean)?,
	-- With ReadRam: whether reads of a page (Address // 256) must go through it now; every page when missing.
	-- The mapper calls Cart.UpdateReadHooks when the answer changes.
	HooksPageReads: ((Page: number) -> boolean)?,
	EndFrame: (() -> ())?,
	-- Lazily clocked expansion audio: clock it through a CPU cycle (called before audio blocks end)
	CatchUpAudio: ((CpuCycle: number) -> ())?,
	-- A soft reset restarted the CPU cycle count: CPU cycle numbers the mapper holds move by Delta (called
	-- after CatchUpAudio to the last cycle before the reset, before the reset's cycles run)
	ShiftCycles: ((Delta: number) -> ())?,
	-- StudyBox: the tape audio played since the last call, as mono int16 samples at the tape's sample rate
	TakeTapeAudio: (() -> (buffer, number))?,
	-- Reports the pulse and saw channels of the expansion audio, always the same channels in the same order
	ReportVoices: ((Report: ReportVoice) -> ())?,
	-- Lower bound on PPU dots until a PPU-driven IRQ could fire; lets the PPU run batched with bus hooks.
	-- HasPendingEffect: a register write or $2007 access still takes effect in the next dots.
	GetDotsUntilIrq: ((HasPendingEffect: boolean) -> number)?,
	-- For mappers with PPU hooks: register writes change nothing those hooks read before calling
	-- Cart.SyncPpuForWrite, so the PPU need not be caught up before every write
	DefersWriteSync: boolean?,
	Serialize: ((Write: (Value: number) -> ()) -> ())?,
	Deserialize: ((Read: () -> number) -> ())?,
	-- The battery-backed regions, in battery order, when the mapper's MesenCE LoadBattery/SaveBattery differ
	-- from the default (Cart.DefaultBatteryRegions)
	BatteryRegions: { BatteryRegion }?,
	-- With Config.HandlesBattery: the battery-backed memory, as Cart.Battery takes it back
	SaveBattery: (() -> buffer?)?,
}

export type Environment = {
	GetOpenBus: () -> number,
	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	HasIrqSource: (Source: number) -> boolean,
	GetCycleCount: () -> number,
	-- The CPU cycle count at the PPU dot being executed (for hooks called from the PPU)
	GetPpuCycleCount: () -> number,
	-- The CPU cycle count MesenCE showed at a PPU dot clock (any past dot while the PPU runs behind the CPU;
	-- with the PPU in lockstep, only the executing dot)
	GetCycleAtPpuDot: (DotClock: number) -> number,
	-- Lower bound on PPU dots until A12 has risen this many times after staying low for 3 CPU cycles
	GetDotsUntilA12Rises: (Rises: number) -> number,
	-- Expansion audio level change made by the mapper's clock of CPU cycle CpuCycle (of the current block)
	AddExpansionAudioDelta: (Channel: number, CpuCycle: number, Delta: number) -> (),
	-- The console's CPU clock rate (Hz)
	CpuClockRate: number,
	-- The console's region ("Ntsc", "Pal" or "Dendy")
	Region: string,
	-- MesenCE's memory manager write (CPU bus handlers and open bus), internal RAM peek (DebugRead) and
	-- the CPU's write-cycle flag
	WriteCpuBus: (Address: number, Value: number) -> (),
	PeekInternalRam: (Address: number) -> number,
	IsCpuWrite: () -> boolean,
	-- NSF INIT state (after the power-on sequence): CPU registers, IRQ sources the CPU takes, internal RAM
	SetCpuRegisters: (A: number, X: number, Y: number, SP: number) -> (),
	SyncPpuForWrite: () -> (),
	SetCpuIrqMask: (Mask: number) -> (),
	ClearInternalRam: () -> (),
	Battery: buffer?,
	-- MesenCE's game config DIP switches
	DipSwitches: number,
	-- VS. System: this cartridge is the DualSystem's sub console, and the VS control manager's PRG/CHR
	-- select bit (bit 2 of the last $4016 write)
	IsVsSubConsole: boolean,
	GetVsPrgChrSelectBit: () -> number,
}

export type Cart = {
	SetCpuMemoryMapping: (StartAddress: number, EndAddress: number, PageNumber: number, MemoryType: number, AccessType: number?) -> (),
	SetCpuMemoryMappingOffset: (StartAddress: number, EndAddress: number, MemoryType: number, SourceOffset: number, Access: number) -> (),
	RemoveCpuMemoryMapping: (StartAddress: number, EndAddress: number) -> (),
	SetPpuMemoryMapping: (StartAddress: number, EndAddress: number, PageNumber: number, ChrType: number?, AccessType: number?) -> (),
	SetPpuMemoryMappingOffset: (StartAddress: number, EndAddress: number, ChrType: number, SourceOffset: number, Access: number) -> (),
	SetPpuMemoryMappingSource: (StartAddress: number, EndAddress: number, Base: number, SourceOffset: number, SourceSize: number, Access: number) -> (),
	RemovePpuMemoryMapping: (StartAddress: number, EndAddress: number) -> (),
	SelectPrgPage: (Slot: number, Page: number, MemoryType: number?) -> (),
	SelectPrgPage2x: (Slot: number, Page: number, MemoryType: number?) -> (),
	SelectPrgPage4x: (Slot: number, Page: number, MemoryType: number?) -> (),
	SelectChrPage: (Slot: number, Page: number, ChrType: number?) -> (),
	SelectChrPage2x: (Slot: number, Page: number, ChrType: number?) -> (),
	SelectChrPage4x: (Slot: number, Page: number, ChrType: number?) -> (),
	SelectChrPage8x: (Slot: number, Page: number, ChrType: number?) -> (),
	SetNametable: (Index: number, NametableIndex: number) -> (),
	SetNametables: (First: number, Second: number, Third: number, Fourth: number) -> (),
	SetMirroringType: (Type: number) -> (),
	GetMirroringType: () -> number,
	-- Save state: the ROM pages the game changed (flash, banks mapped writable), the RAM (everything after the
	-- ROM in Memory), register ranges, CPU and PPU slots, mirroring, then the mapper's own state
	-- (Hooks.Serialize)
	Serialize: (Writer: SaveState.Writer) -> (),
	Deserialize: (Reader: SaveState.Reader) -> (),
	AddRegisterRange: (StartAddress: number, EndAddress: number, Operation: number?) -> (),
	RemoveRegisterRange: (StartAddress: number, EndAddress: number, Operation: number?) -> (),
	GetPowerOnByte: (DefaultValue: number?) -> number,
	-- DIP switch settings (MesenCE's game config default: all off)
	GetDipSwitches: () -> number,
	HasChrRam: () -> boolean,
	HasChrRom: () -> boolean,
	-- Position in Memory of nametable Index (MesenCE's GetNametable; the first one when out of range)
	GetNametableBase: (Index: number) -> number,
	GetPrgPageCount: () -> number,
	GetChrRomPageCount: () -> number,
	InternalRead: (Address: number) -> number,
	WritePrgRam: (Address: number, Value: number) -> (),
	InternalWriteRam: (Address: number, Value: number) -> (),
	InternalReadVram: (Address: number, OperationType: number?) -> number,
	InternalWriteVram: (Address: number, Value: number) -> (),
	DebugReadVram: (Address: number) -> number,

	Read: (Address: number) -> number,
	Write: (Address: number, Value: number) -> (),
	ReadVram: (Address: number, OperationType: number) -> number,
	WriteVram: (Address: number, Value: number) -> (),
	VramAddressChange: ((Address: number) -> ())?,
	VramHookA12Only: boolean,
	CpuClock: (() -> ())?,
	Hooks: Hooks,
	ExtraReadAddresses: { number },

	SetIrqSource: (Source: number) -> (),
	ClearIrqSource: (Source: number) -> (),
	HasIrqSource: (Source: number) -> boolean,
	GetCycleCount: () -> number,
	GetPpuCycleCount: () -> number,
	-- The executing PPU dot's clock (set by the console once the PPU exists)
	GetPpuDotClock: () -> number,
	-- MesenCE's PPU GetFrameCycle: (scanline + 1) * 341 + dot (set by the console once the PPU exists)
	GetPpuFrameCycle: () -> number,
	GetCycleAtPpuDot: (DotClock: number) -> number,
	GetDotsUntilA12Rises: (Rises: number) -> number,
	AddExpansionAudioDelta: (Channel: number, CpuCycle: number, Delta: number) -> (),
	CpuClockRate: number,
	Region: string,
	WriteCpuBus: (Address: number, Value: number) -> (),
	PeekInternalRam: (Address: number) -> number,
	IsCpuWrite: () -> boolean,
	GetOpenBus: () -> number,
	SetCpuRegisters: (A: number, X: number, Y: number, SP: number) -> (),
	SetCpuIrqMask: (Mask: number) -> (),
	ClearInternalRam: () -> (),
	IsVsSubConsole: boolean,
	GetVsPrgChrSelectBit: () -> number,
	-- Catches the PPU up to the current point of the CPU cycle: a mapper clock that switches what the PPU
	-- renders calls it first (MesenCE's PPU runs before ProcessCpuClock; here it may run behind the CPU)
	SyncPpu: () -> (),
	-- During a CPU write to the cartridge, catches the PPU up to it (once): called before changing what the
	-- PPU sees. The CHR and nametable mapping functions call it themselves.
	SyncPpuForWrite: () -> (),
	-- VS DualSystem: map the work RAM (save RAM with a battery) at $6000-$7FFF without mirroring, or
	-- unmap it (MesenCE's SwapMemoryAccess); SharedRamBase/SharedRamSize locate it in Memory
	SetSharedRamAccess: (HasAccess: boolean) -> (),
	SharedRamBase: number,
	SharedRamSize: number,
	-- The battery-backed memory (nil without any): the mapper's battery regions, else the default ones
	GetBattery: () -> buffer?,
	-- The battery contents the console was created with, for mappers that handle their battery
	Battery: buffer?,
	-- MesenCE's BaseMapper::LoadBattery/SaveBattery: the save RAM (with a battery), then CHR RAM (CHR battery)
	DefaultBatteryRegions: { BatteryRegion },

	Info: RomLoader.RomInfo,
	System: string,
	VsType: number,
	Memory: buffer,
	PrgRomBase: number,
	ChrRomBase: number,
	ChrRamBase: number,
	WorkRamBase: number,
	SaveRamBase: number,
	MapperRamBase: number,
	NametableBase: number,
	ScratchBase: number,
	PrgSize: number,
	ChrRomSize: number,
	ChrRamSize: number,
	WorkRamSize: number,
	SaveRamSize: number,
	MapperRamSize: number,
	NametableCount: number,
	HasDefaultWorkRam: boolean,
	HasChrBattery: boolean,
	InternalRamSize: number,
	PrgPage: { number },
	PrgReadable: { number },
	PrgWritable: { number },
	-- PrgReadable for the pages from $6000 whose CPU reads have no side effects, -1 for the others
	PrgDirect: { number },
	UpdateReadHooks: () -> (),
	ChrPage: { number },
	ChrReadable: { number },
	ChrWritable: { number },
	-- Stepped when the PPU page tables change, and when CHR ROM or RAM contents change
	ChrMapVersion: number,
	ChrVersion: number,
	-- Writes a byte of a mapped PPU page (Position in Memory)
	WriteVramPage: (Position: number, Value: number) -> (),
}

export type Mapper = {
	Configure: (Info: RomLoader.RomInfo) -> Config,
	Create: (Cart: Cart) -> Hooks,
}

const function PpuNotConnected(): number
	error("the PPU is not connected yet")
end

-- Copies the regions out of the battery, one after the other (a short battery fills what it reaches)
const function LoadBatteryRegions(Battery: buffer, Regions: { BatteryRegion })
	local Offset = 0

	for _, Region in Regions do
		const Size = math.clamp(buffer.len(Battery) - Offset, 0, Region.Size)

		if Size > 0 then
			buffer.copy(Region.Source, Region.Base, Battery, Offset, Size)
		end

		Offset += Region.Size
	end
end

-- The regions one after the other in a new buffer; Previous is the battery the console was created with
const function SaveBatteryRegions(Regions: { BatteryRegion }, Previous: buffer?): buffer?
	if #Regions == 0 then
		return nil
	end

	local Size = 0

	for _, Region in Regions do
		Size += Region.Size
	end

	const Battery = buffer.create(Size)
	local Offset = 0

	for _, Region in Regions do
		local Source = Region.Source
		local Base = Region.Base
		const Original = Region.Original

		if Previous and Original and buffer.len(Previous) >= Offset + Region.Size then
			local Unchanged = true

			for Index = 0, Region.Size - 1 do
				if buffer.readu8(Source, Base + Index) ~= buffer.readu8(Original, Index) then
					Unchanged = false
					break
				end
			end

			if Unchanged then
				Source = Previous
				Base = Offset
			end
		end

		if Region.Size > 0 then
			buffer.copy(Battery, Offset, Source, Base, Region.Size)
		end

		Offset += Region.Size
	end

	return Battery
end

function Cartridge.New(Info: RomLoader.RomInfo, Mapper: Mapper, Env: Environment): Cart
	const Config = Mapper.Configure(Info)
	const Cart = {} :: Cart
	Cart.ChrMapVersion = 0
	Cart.ChrVersion = 0

	const HasBattery = Info.HasBattery
	const ConfigSaveRamSize = Config.SaveRamSize or 0x2000
	const ConfigWorkRamSize = Config.WorkRamSize or 0x2000

	local HasDefaultWorkRam = false
	local SaveRamSize: number
	local WorkRamSize: number

	if Info.SaveRamSize == -1 then
		SaveRamSize = if HasBattery then ConfigSaveRamSize else 0
		HasDefaultWorkRam = SaveRamSize > 0
	elseif Config.ForceSaveRamSize then
		SaveRamSize = ConfigSaveRamSize
	else
		SaveRamSize = Info.SaveRamSize
	end

	if Info.WorkRamSize == -1 then
		WorkRamSize = if HasBattery then 0 else ConfigWorkRamSize
		HasDefaultWorkRam = WorkRamSize > 0
	elseif Config.ForceWorkRamSize then
		WorkRamSize = ConfigWorkRamSize
	else
		WorkRamSize = Info.WorkRamSize
	end

	const PrgSize = buffer.len(Info.Prg)
	const ChrRomSize = buffer.len(Info.Chr)
	const MapperRamSize = Config.MapperRamSize or 0
	const HasChrBattery = Info.SaveChrRamSize > 0 or Config.ForceChrBattery == true

	local NametableCount = Config.NametableCount or 0

	if NametableCount == 0 then
		NametableCount = if Info.Mirroring == Cartridge.FourScreens then 4 else 2
	end

	const NametableRamSize = NametableCount * NametableSize

	-- CHR RAM sizing, including MesenCE's CHR-NVRAM merge for NES 2.0 headers
	local ChrRamSize = 0
	local TotalChrRam = -1

	if Info.ChrRamSize >= 0 or Info.SaveChrRamSize >= 0 then
		TotalChrRam = math.max(Info.ChrRamSize, 0) + math.max(Info.SaveChrRamSize, 0)
	end

	const DefaultChrRamSize = if (Config.ChrRamSize or 0) > 0 then Config.ChrRamSize :: number else 0x2000

	if ChrRomSize == 0 then
		ChrRamSize = if TotalChrRam >= 0 then TotalChrRam else DefaultChrRamSize
	elseif TotalChrRam >= 0 then
		ChrRamSize = TotalChrRam
	elseif (Config.ChrRamSize or 0) > 0 then
		ChrRamSize = DefaultChrRamSize
	end

	-- Unified memory layout
	const PrgRomBase = 0
	const ChrRomBase = PrgRomBase + PrgSize
	const ChrRamBase = ChrRomBase + ChrRomSize
	const WorkRamBase = ChrRamBase + ChrRamSize
	const SaveRamBase = WorkRamBase + WorkRamSize
	const MapperRamBase = SaveRamBase + SaveRamSize
	const NametableBase = MapperRamBase + MapperRamSize
	const ScratchBase = NametableBase + NametableRamSize
	const Memory = buffer.create(ScratchBase + (Config.ScratchSize or 0))

	buffer.copy(Memory, PrgRomBase, Info.Prg)
	buffer.copy(Memory, ChrRomBase, Info.Chr)

	if const Trainer = Info.Trainer then
		if WorkRamSize >= 0x2000 then
			buffer.copy(Memory, WorkRamBase + 0x1000, Trainer, 0, 512)
		elseif SaveRamSize >= 0x2000 then
			buffer.copy(Memory, SaveRamBase + 0x1000, Trainer, 0, 512)
		end
	end

	-- Page sizes are capped at the size of their memory (UpdatePageSizes)
	const PrgRomPageSize = math.min(Config.PrgPageSize, PrgSize)
	const SaveRamPageSize = math.min(Config.SaveRamPageSize or 0x2000, SaveRamSize)
	const WorkRamPageSize = math.min(Config.WorkRamPageSize or 0x2000, WorkRamSize)
	const ChrRomPageSize = math.min(Config.ChrPageSize, ChrRomSize)
	const ChrRamPageSize = math.min(Config.ChrRamPageSize or Config.ChrPageSize, ChrRamSize)

	const PrgBases = { [Cartridge.PrgRom] = PrgRomBase, [Cartridge.SaveRam] = SaveRamBase, [Cartridge.WorkRam] = WorkRamBase, [Cartridge.PrgMapperRam] = MapperRamBase }
	const PrgSizes = { [Cartridge.PrgRom] = PrgSize, [Cartridge.SaveRam] = SaveRamSize, [Cartridge.WorkRam] = WorkRamSize, [Cartridge.PrgMapperRam] = MapperRamSize }
	const ChrBases = { [Cartridge.ChrRom] = ChrRomBase, [Cartridge.ChrRam] = ChrRamBase, [Cartridge.NametableRam] = NametableBase, [Cartridge.ChrMapperRam] = MapperRamBase }
	const ChrSizes = { [Cartridge.ChrRom] = ChrRomSize, [Cartridge.ChrRam] = ChrRamSize, [Cartridge.NametableRam] = NametableRamSize, [Cartridge.ChrMapperRam] = MapperRamSize }

	const PrgPage = table.create(256, -1)

	PrgPage[0] = -1

	const PrgReadable = table.create(256, -1)

	PrgReadable[0] = -1

	const PrgWritable = table.create(256, -1)

	PrgWritable[0] = -1

	const PrgSlotType = table.create(256, Cartridge.PrgRom)

	PrgSlotType[0] = Cartridge.PrgRom

	const PrgSlotOffset = table.create(256, -1)

	PrgSlotOffset[0] = -1

	const PrgSlotAccess = table.create(256, Cartridge.NoAccess)

	PrgSlotAccess[0] = Cartridge.NoAccess

	const ChrPage = table.create(64, -1)

	ChrPage[0] = -1

	const ChrReadable = table.create(64, -1)

	ChrReadable[0] = -1

	const ChrWritable = table.create(64, -1)

	ChrWritable[0] = -1

	const ChrSlotType = table.create(64, Cartridge.ChrDefault)

	ChrSlotType[0] = Cartridge.ChrDefault

	const ChrSlotOffset = table.create(64, -1)

	ChrSlotOffset[0] = -1

	const ChrSlotAccess = table.create(64, Cartridge.NoAccess)

	ChrSlotAccess[0] = Cartridge.NoAccess

	-- Bit 1: read register, bit 2: write register
	const RegisterFlags = buffer.create(0x10000)

	const AllowRegisterRead = Config.AllowRegisterRead == true
	const HasBusConflicts = if Info.BusConflicts == 1 then true elseif Info.BusConflicts == 2 then false else Config.HasBusConflicts == true

	local MirroringType = Info.Mirroring
	local Hooks: Hooks = {}

	const PrgDirect = table.create(256, -1)
	PrgDirect[0] = -1
	-- Pages with read registers, and pages the mapper's ReadRam hook wants
	const HasReadRegister = table.create(256, false)
	HasReadRegister[0] = false
	const IsReadHooked = table.create(256, false)
	IsReadHooked[0] = false

	const function UpdatePrgDirect(Page: number)
		PrgDirect[Page] = if Page < 0x60 or HasReadRegister[Page] or IsReadHooked[Page] then -1 else PrgReadable[Page]
	end

	const function UpdateReadRegisters(FirstPage: number, LastPage: number)
		if not AllowRegisterRead then
			return
		end

		for Page = FirstPage, LastPage do
			HasReadRegister[Page] = false

			for Address = Page * 0x100, Page * 0x100 + 0xFF do
				if bit32.btest(buffer.readu8(RegisterFlags, Address), Cartridge.RegisterRead) then
					HasReadRegister[Page] = true

					break
				end
			end

			UpdatePrgDirect(Page)
		end
	end

	const function SetPageAccess(Pages: { number }, Readable: { number }, Writable: { number }, Index: number, Base: number, Access: number)
		Pages[Index] = Base
		Readable[Index] = if Base >= 0 and bit32.btest(Access, Cartridge.Read) then Base else -1
		Writable[Index] = if Base >= 0 and bit32.btest(Access, Cartridge.Write) then Base else -1
	end

	-- Mapping requests that repeat the mapping in place are skipped (mappers remap every bank on each
	-- register write). A request is remembered at its first slot; changing any of its slots forgets it.
	const PrgRequest = table.create(256, -1)
	PrgRequest[0] = -1
	const PrgRequestOwner = table.create(256, -1)
	PrgRequestOwner[0] = -1
	const ChrRequest = table.create(64, -1)
	ChrRequest[0] = -1
	const ChrRequestOwner = table.create(64, -1)
	ChrRequestOwner[0] = -1

	const function SetPrgSlot(Index: number, Base: number, Access: number)
		const Owner = PrgRequestOwner[Index]
		if Owner >= 0 then
			PrgRequest[Owner] = -1
			PrgRequestOwner[Index] = -1
		end
		SetPageAccess(PrgPage, PrgReadable, PrgWritable, Index, Base, Access)
		UpdatePrgDirect(Index)
	end

	const function SetChrSlot(Index: number, Base: number, Access: number)
		const Owner = ChrRequestOwner[Index]
		if Owner >= 0 then
			ChrRequest[Owner] = -1
			ChrRequestOwner[Index] = -1
		end

		const Readable = if bit32.btest(Access, Cartridge.Read) then Base else -1
		const Writable = if bit32.btest(Access, Cartridge.Write) then Base else -1

		if ChrReadable[Index] ~= Readable or ChrWritable[Index] ~= Writable then
			Cart.SyncPpuForWrite()
			Cart.ChrMapVersion += 1
		end

		SetPageAccess(ChrPage, ChrReadable, ChrWritable, Index, Base, Access)
	end

	-- MesenCE's SetCpuMemoryMapping(start, end, source, sourceOffset, sourceSize, accessType): Base is the
	-- region base in Memory, -1 for no source
	const function MapCpuSource(StartAddress: number, EndAddress: number, Base: number, SourceOffset: number, SourceSize: number, Access: number)
		if bit32.btest(StartAddress, 0xFF) or EndAddress % 0x100 ~= 0xFF then
			return
		end

		local Offset = SourceOffset

		for Index = bit32.rshift(StartAddress, 8), bit32.rshift(EndAddress, 8) do
			if Access ~= 0 and Base >= 0 and SourceSize > 0 and (SourceSize < 0x100 or Offset <= SourceSize - 0x100) then
				const FinalAccess = if Access ~= -1 then Access else Cartridge.ReadWrite

				SetPrgSlot(Index, Base + Offset, FinalAccess)
				PrgSlotAccess[Index] = FinalAccess
			else
				SetPrgSlot(Index, -1, Cartridge.NoAccess)
				PrgSlotAccess[Index] = Cartridge.NoAccess
			end

			Offset += 0x100
		end
	end

	-- MesenCE's SetCpuMemoryMapping(start, end, type, sourceOffset, accessType)
	const function MapCpuOffset(StartAddress: number, EndAddress: number, MemoryType: number, SourceOffset: number, Access: number)
		const SourceSize = PrgSizes[MemoryType]
		const FirstSlot = bit32.rshift(StartAddress, 8)
		const SlotCount = bit32.rshift(EndAddress - StartAddress + 1, 8)

		local Offset = SourceOffset

		for Index = 0, SlotCount - 1 do
			if SourceSize == 0 or Access == 0 then
				SetPrgSlot(Index, -1, Cartridge.NoAccess)
				PrgSlotAccess[Index] = Cartridge.NoAccess
			else
				while Offset >= SourceSize do
					Offset -= SourceSize
				end

				PrgSlotOffset[FirstSlot + Index] = Offset + Index * 0x100
				PrgSlotType[FirstSlot + Index] = MemoryType
				PrgSlotAccess[FirstSlot + Index] = Access
			end
		end

		MapCpuSource(StartAddress, EndAddress, PrgBases[MemoryType], Offset, SourceSize, Access)
	end

	-- MesenCE's SetCpuMemoryMapping(start, end, pageNumber, type, accessType)
	function Cart.SetCpuMemoryMapping(StartAddress: number, EndAddress: number, PageNumber: number, MemoryType: number, AccessType: number?)
		if bit32.btest(StartAddress, 0xFF) or EndAddress % 0x100 ~= 0xFF or StartAddress > 0xFF00 or EndAddress <= StartAddress then
			return
		end

		local PageCount: number
		local PageSize: number
		local DefaultAccess = Cartridge.Read

		if MemoryType == Cartridge.PrgRom then
			PageSize = PrgRomPageSize
			PageCount = if PageSize > 0 then PrgSize // PageSize else 0
		elseif MemoryType == Cartridge.SaveRam then
			PageSize = SaveRamPageSize

			if PageSize == 0 then
				return
			end

			PageCount = SaveRamSize // PageSize
			DefaultAccess = Cartridge.ReadWrite
		elseif MemoryType == Cartridge.WorkRam then
			PageSize = WorkRamPageSize

			if PageSize == 0 then
				return
			end

			PageCount = WorkRamSize // PageSize
			DefaultAccess = Cartridge.ReadWrite
		else
			error("invalid PRG memory type")
		end

		if PageCount == 0 then
			return
		end

		-- The page number is an int16 in MesenCE; negative pages count from the end (page counts are not always powers of 2)
		local Page = PageNumber % 0x10000

		if Page >= 0x8000 then
			Page -= 0x10000
		end

		Page = if Page < 0 then PageCount + Page else Page % PageCount

		const Access = if AccessType ~= nil and AccessType ~= -1 then AccessType else DefaultAccess

		const FirstSlot = bit32.rshift(StartAddress, 8)
		const Request = ((EndAddress * 0x100000 + Page) * 16 + MemoryType) * 16 + Access
		if PrgRequest[FirstSlot] == Request then
			return
		end

		if EndAddress - StartAddress >= PageSize then
			local Address = StartAddress

			while Address <= EndAddress - PageSize + 1 do
				MapCpuOffset(Address, Address + PageSize - 1, MemoryType, Page * PageSize, Access)
				Address += PageSize
				Page += 1
				Page = if Page < 0 then PageCount + Page else Page % PageCount
			end
		else
			MapCpuOffset(StartAddress, EndAddress, MemoryType, Page * PageSize, Access)
		end

		PrgRequest[FirstSlot] = Request
		for Index = FirstSlot, bit32.rshift(EndAddress, 8) do
			PrgRequestOwner[Index] = FirstSlot
		end
	end

	function Cart.SetCpuMemoryMappingOffset(StartAddress: number, EndAddress: number, MemoryType: number, SourceOffset: number, Access: number)
		MapCpuOffset(StartAddress, EndAddress, MemoryType, SourceOffset, Access)
	end

	function Cart.RemoveCpuMemoryMapping(StartAddress: number, EndAddress: number)
		const FirstSlot = bit32.rshift(StartAddress, 8)

		for Index = 0, bit32.rshift(EndAddress - StartAddress + 1, 8) - 1 do
			PrgSlotOffset[FirstSlot + Index] = -1
			PrgSlotType[FirstSlot + Index] = Cartridge.PrgRom
			PrgSlotAccess[FirstSlot + Index] = Cartridge.NoAccess
		end

		MapCpuSource(StartAddress, EndAddress, -1, 0, 0, Cartridge.NoAccess)
	end

	-- MesenCE's SetPpuMemoryMapping(start, end, sourceMemory, sourceOffset, sourceSize, accessType)
	const function MapPpuSource(StartAddress: number, EndAddress: number, Base: number, SourceOffset: number, SourceSize: number, Access: number)
		if bit32.btest(StartAddress, 0xFF) or EndAddress % 0x100 ~= 0xFF then
			return
		end

		local Offset = SourceOffset

		for Index = bit32.rshift(StartAddress, 8), bit32.rshift(EndAddress, 8) do
			if Access ~= 0 and Base >= 0 and SourceSize > 0 and (SourceSize < 0x100 or Offset <= SourceSize - 0x100) then
				const FinalAccess = if Access ~= -1 then Access else Cartridge.ReadWrite

				SetChrSlot(Index, Base + Offset, FinalAccess)
				ChrSlotAccess[Index] = FinalAccess
			else
				SetChrSlot(Index, -1, Cartridge.NoAccess)
				ChrSlotAccess[Index] = Cartridge.NoAccess
			end

			Offset += 0x100
		end
	end

	const function ResolveChrType(MemoryType: number): number
		if MemoryType == Cartridge.ChrDefault then
			return if ChrRomSize > 0 then Cartridge.ChrRom else Cartridge.ChrRam
		end

		return MemoryType
	end

	-- MesenCE's SetPpuMemoryMapping(start, end, type, sourceOffset, accessType)
	const function MapPpuOffset(StartAddress: number, EndAddress: number, ChrType: number, SourceOffset: number, Access: number)
		const MemoryType = ResolveChrType(ChrType)
		const SourceSize = ChrSizes[MemoryType]
		const FirstSlot = bit32.rshift(StartAddress, 8)
		const SlotCount = bit32.rshift(EndAddress - StartAddress + 1, 8)

		local Offset = SourceOffset

		for Index = 0, SlotCount - 1 do
			if SourceSize == 0 or Access == 0 then
				SetChrSlot(Index, -1, Cartridge.NoAccess)
				ChrSlotAccess[Index] = Cartridge.NoAccess
			else
				while Offset >= SourceSize do
					Offset -= SourceSize
				end

				ChrSlotOffset[FirstSlot + Index] = Offset + Index * 256
				ChrSlotType[FirstSlot + Index] = MemoryType
				ChrSlotAccess[FirstSlot + Index] = Access
			end
		end

		MapPpuSource(StartAddress, EndAddress, ChrBases[MemoryType], Offset, SourceSize, Access)
	end

	-- MesenCE's SetPpuMemoryMapping(start, end, pageNumber, type, accessType)
	function Cart.SetPpuMemoryMapping(StartAddress: number, EndAddress: number, PageNumber: number, ChrType: number?, AccessType: number?)
		if bit32.btest(StartAddress, 0xFF) or EndAddress % 0x100 ~= 0xFF or StartAddress > 0x3F00 or EndAddress > 0x3FFF or EndAddress <= StartAddress then
			return
		end

		const MemoryType = ResolveChrType(ChrType or Cartridge.ChrDefault)
		local PageCount: number
		local PageSize: number
		local DefaultAccess = Cartridge.Read

		if MemoryType == Cartridge.ChrRom then
			PageSize = ChrRomPageSize

			if PageSize == 0 then
				return
			end

			PageCount = ChrRomSize // PageSize
		elseif MemoryType == Cartridge.ChrRam then
			PageSize = ChrRamPageSize

			if PageSize == 0 then
				return
			end

			PageCount = ChrRamSize // PageSize
			DefaultAccess = Cartridge.ReadWrite
		elseif MemoryType == Cartridge.NametableRam then
			PageSize = NametableSize
			PageCount = NametableCount
			DefaultAccess = Cartridge.ReadWrite
		else
			error("invalid CHR memory type")
		end

		if PageCount == 0 then
			return
		end

		-- The page number is a uint16 in MesenCE
		local Page = PageNumber % 0x10000 % PageCount

		const FirstSlot = bit32.rshift(StartAddress, 8)
		const Request = ((EndAddress * 0x100000 + Page) * 16 + MemoryType) * 16 + (if AccessType ~= nil then AccessType + 1 else 0)
		if ChrRequest[FirstSlot] == Request then
			return
		end

		if EndAddress - StartAddress >= PageSize then
			local Address = StartAddress

			while Address <= EndAddress - PageSize + 1 do
				MapPpuOffset(Address, Address + PageSize - 1, MemoryType, Page * PageSize, if AccessType ~= nil then AccessType else -1)
				Address += PageSize
				Page = (Page + 1) % PageCount
			end
		else
			MapPpuOffset(StartAddress, EndAddress, MemoryType, Page * PageSize, if AccessType ~= nil and AccessType ~= -1 then AccessType else DefaultAccess)
		end

		ChrRequest[FirstSlot] = Request
		for Index = FirstSlot, bit32.rshift(EndAddress, 8) do
			ChrRequestOwner[Index] = FirstSlot
		end
	end

	function Cart.SetPpuMemoryMappingOffset(StartAddress: number, EndAddress: number, ChrType: number, SourceOffset: number, Access: number)
		MapPpuOffset(StartAddress, EndAddress, ChrType, SourceOffset, Access)
	end

	-- MesenCE's SetPpuMemoryMapping with a raw source buffer: Base is its position in Memory
	function Cart.SetPpuMemoryMappingSource(StartAddress: number, EndAddress: number, Base: number, SourceOffset: number, SourceSize: number, Access: number)
		MapPpuSource(StartAddress, EndAddress, Base, SourceOffset, SourceSize, Access)
	end

	function Cart.RemovePpuMemoryMapping(StartAddress: number, EndAddress: number)
		const FirstSlot = bit32.rshift(StartAddress, 8)

		for Index = 0, bit32.rshift(EndAddress - StartAddress + 1, 8) - 1 do
			ChrSlotOffset[FirstSlot + Index] = -1
			ChrSlotType[FirstSlot + Index] = Cartridge.ChrDefault
			ChrSlotAccess[FirstSlot + Index] = Cartridge.NoAccess
		end

		MapPpuSource(StartAddress, EndAddress, -1, 0, 0, Cartridge.NoAccess)
	end

	function Cart.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		const PrgType = MemoryType or Cartridge.PrgRom

		if PrgSize < 0x8000 and Config.PrgPageSize > PrgSize then
			-- PRG is smaller than the page: mirror the whole PRG across $8000-$FFFF (as NROM-128)
			for MirrorSlot = 0, 0x8000 // PrgSize - 1 do
				const StartAddress = 0x8000 + MirrorSlot * PrgSize

				Cart.SetCpuMemoryMapping(StartAddress, StartAddress + PrgSize - 1, 0, PrgType)
			end
		else
			const StartAddress = 0x8000 + Slot * PrgRomPageSize

			Cart.SetCpuMemoryMapping(StartAddress, StartAddress + PrgRomPageSize - 1, Page, PrgType)
		end
	end

	function Cart.SelectPrgPage2x(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot * 2, Page, MemoryType)
		Cart.SelectPrgPage(Slot * 2 + 1, Page + 1, MemoryType)
	end

	function Cart.SelectPrgPage4x(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage2x(Slot * 2, Page, MemoryType)
		Cart.SelectPrgPage2x(Slot * 2 + 1, Page + 2, MemoryType)
	end

	function Cart.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		local MemoryType = ChrType or Cartridge.ChrDefault
		local PageSize: number

		if MemoryType == Cartridge.NametableRam then
			PageSize = NametableSize
		else
			MemoryType = ResolveChrType(MemoryType)
			PageSize = if MemoryType == Cartridge.ChrRam then ChrRamPageSize else ChrRomPageSize
		end

		const StartAddress = Slot * PageSize

		Cart.SetPpuMemoryMapping(StartAddress, StartAddress + PageSize - 1, Page, MemoryType)
	end

	function Cart.SelectChrPage2x(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot * 2, Page, ChrType)
		Cart.SelectChrPage(Slot * 2 + 1, Page + 1, ChrType)
	end

	function Cart.SelectChrPage4x(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage2x(Slot * 2, Page, ChrType)
		Cart.SelectChrPage2x(Slot * 2 + 1, Page + 2, ChrType)
	end

	-- MesenCE's SelectChrPage8x passes "slot" (not slot * 2) to its first half, reproduced here
	function Cart.SelectChrPage8x(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage4x(Slot, Page, ChrType)
		Cart.SelectChrPage4x(Slot * 2 + 1, Page + 4, ChrType)
	end

	function Cart.SetNametable(Index: number, NametableIndex: number)
		if NametableIndex >= NametableCount then
			return
		end

		Cart.SetPpuMemoryMapping(0x2000 + Index * 0x400, 0x2000 + (Index + 1) * 0x400 - 1, NametableIndex, Cartridge.NametableRam)
		Cart.SetPpuMemoryMapping(0x3000 + Index * 0x400, 0x3000 + (Index + 1) * 0x400 - 1, NametableIndex, Cartridge.NametableRam)
	end

	function Cart.SetNametables(First: number, Second: number, Third: number, Fourth: number)
		Cart.SetNametable(0, First)
		Cart.SetNametable(1, Second)
		Cart.SetNametable(2, Third)
		Cart.SetNametable(3, Fourth)
	end

	function Cart.SetMirroringType(Type: number)
		MirroringType = Type

		if Type == Cartridge.Vertical then
			Cart.SetNametables(0, 1, 0, 1)
		elseif Type == Cartridge.Horizontal then
			Cart.SetNametables(0, 0, 1, 1)
		elseif Type == Cartridge.FourScreens then
			Cart.SetNametables(0, 1, 2, 3)
		elseif Type == Cartridge.ScreenAOnly then
			Cart.SetNametables(0, 0, 0, 0)
		elseif Type == Cartridge.ScreenBOnly then
			Cart.SetNametables(1, 1, 1, 1)
		end
	end

	function Cart.GetMirroringType(): number
		return MirroringType
	end

	const SlotTables = { PrgPage, PrgReadable, PrgWritable, PrgSlotType, PrgSlotOffset, PrgSlotAccess }
	const ChrSlotTables = { ChrPage, ChrReadable, ChrWritable, ChrSlotType, ChrSlotOffset, ChrSlotAccess }
	const RomRegions = { { Base = PrgRomBase, Original = Info.Prg }, { Base = ChrRomBase, Original = Info.Chr } }

	function Cart.Serialize(Writer: SaveState.Writer)
		const Write = Writer.Write

		for _, Region in RomRegions do
			const Size = buffer.len(Region.Original)

			for Offset = 0, Size - 1, RomPageSize do
				const Count = math.min(RomPageSize, Size - Offset)

				if buffer.readstring(Memory, Region.Base + Offset, Count) ~= buffer.readstring(Region.Original, Offset, Count) then
					Write(Offset)
					Writer.WriteBlock(Memory, Region.Base + Offset, Count)
				end
			end

			Write(-1)
		end

		Writer.WriteBlock(Memory, ChrRamBase, buffer.len(Memory) - ChrRamBase)
		Writer.WriteBlock(RegisterFlags, 0, buffer.len(RegisterFlags))

		for _, Table in SlotTables do
			for Slot = 0, 255 do
				Write(Table[Slot])
			end
		end

		for _, Table in ChrSlotTables do
			for Slot = 0, 63 do
				Write(Table[Slot])
			end
		end

		Write(MirroringType)

		if const Serialize = Cart.Hooks.Serialize then
			Serialize(Write)
		end
	end

	function Cart.Deserialize(Reader: SaveState.Reader)
		const Read = Reader.Read

		for _, Region in RomRegions do
			buffer.copy(Memory, Region.Base, Region.Original)

			local Offset = Read()

			while Offset >= 0 do
				Reader.ReadBlock(Memory, Region.Base + Offset, math.min(RomPageSize, buffer.len(Region.Original) - Offset))
				Offset = Read()
			end
		end

		Reader.ReadBlock(Memory, ChrRamBase, buffer.len(Memory) - ChrRamBase)
		Reader.ReadBlock(RegisterFlags, 0, buffer.len(RegisterFlags))

		for _, Table in SlotTables do
			for Slot = 0, 255 do
				Table[Slot] = Read()
			end
		end

		for _, Table in ChrSlotTables do
			for Slot = 0, 63 do
				Table[Slot] = Read()
			end
		end

		MirroringType = Read()

		-- The skipped-request records describe mappings made before the load
		for Slot = 0, 255 do
			PrgRequest[Slot] = -1
			PrgRequestOwner[Slot] = -1
		end

		for Slot = 0, 63 do
			ChrRequest[Slot] = -1
			ChrRequestOwner[Slot] = -1
		end

		if const Deserialize = Cart.Hooks.Deserialize then
			Deserialize(Read)
		end

		UpdateReadRegisters(0, 0xFF)
		Cart.UpdateReadHooks()
		Cart.ChrMapVersion += 1
		Cart.ChrVersion += 1
	end

	function Cart.AddRegisterRange(StartAddress: number, EndAddress: number, Operation: number?)
		const Mask = Operation or Cartridge.RegisterAny

		for Address = StartAddress, EndAddress do
			buffer.writeu8(RegisterFlags, Address, bit32.bor(buffer.readu8(RegisterFlags, Address), Mask))
		end

		UpdateReadRegisters(StartAddress // 0x100, EndAddress // 0x100)
	end

	function Cart.RemoveRegisterRange(StartAddress: number, EndAddress: number, Operation: number?)
		const Mask = bit32.bnot(Operation or Cartridge.RegisterAny)

		for Address = StartAddress, EndAddress do
			buffer.writeu8(RegisterFlags, Address, bit32.band(buffer.readu8(RegisterFlags, Address), Mask))
		end

		UpdateReadRegisters(StartAddress // 0x100, EndAddress // 0x100)
	end

	function Cart.UpdateReadHooks()
		for Page = 0, 0xFF do
			IsReadHooked[Page] = Hooks.ReadRam ~= nil and (Hooks.HooksPageReads == nil or Hooks.HooksPageReads(Page))
			UpdatePrgDirect(Page)
		end
	end

	-- Random power-on state is disabled in the fixed configuration
	function Cart.GetPowerOnByte(DefaultValue: number?): number
		return DefaultValue or 0
	end

	function Cart.GetDipSwitches(): number
		return bit32.band(Env.DipSwitches, bit32.lshift(1, Config.DipSwitchCount or 0) - 1)
	end

	function Cart.HasChrRam(): boolean
		return Cart.ChrRamSize > 0
	end

	function Cart.HasChrRom(): boolean
		return ChrRomSize > 0
	end

	function Cart.GetNametableBase(Index: number): number
		if Index >= NametableCount then
			return NametableBase
		end
		return NametableBase + Index * NametableSize
	end

	function Cart.GetPrgPageCount(): number
		return if PrgRomPageSize > 0 then PrgSize // PrgRomPageSize else 0
	end

	function Cart.GetChrRomPageCount(): number
		return if ChrRomPageSize > 0 then ChrRomSize // ChrRomPageSize else 0
	end

	-- MesenCE's InternalRead: register reads, mapped PRG, else open bus
	function Cart.InternalRead(Address: number): number
		if AllowRegisterRead and bit32.btest(buffer.readu8(RegisterFlags, Address), Cartridge.RegisterRead) then
			return (Hooks.ReadRegister :: (number) -> number)(Address)
		end

		const Base = PrgReadable[bit32.rshift(Address, 8)]

		if Base >= 0 then
			return buffer.readu8(Memory, Base + Address % 0x100)
		end

		return Env.GetOpenBus()
	end

	function Cart.WritePrgRam(Address: number, Value: number)
		const Base = PrgWritable[bit32.rshift(Address, 8)]

		if Base >= 0 then
			buffer.writeu8(Memory, Base + Address % 0x100, Value)
		end
	end

	function Cart.InternalWriteRam(Address: number, Value: number)
		if bit32.btest(buffer.readu8(RegisterFlags, Address), Cartridge.RegisterWrite) then
			local RegisterValue = Value

			if HasBusConflicts then
				RegisterValue = bit32.band(RegisterValue, buffer.readu8(Memory, PrgPage[bit32.rshift(Address, 8)] + Address % 0x100))
			end

			if const WriteRegister = Hooks.WriteRegister then
				WriteRegister(Address, RegisterValue)
			end
		else
			Cart.WritePrgRam(Address, Value)
		end
	end

	function Cart.InternalReadVram(Address: number): number
		const Base = ChrReadable[bit32.rshift(Address, 8)]

		if Base >= 0 then
			return buffer.readu8(Memory, Base + Address % 0x100)
		end
		-- Open bus: the low byte of the address
		return Address % 0x100
	end

	-- Writes a byte of a PPU page
	function Cart.WriteVramPage(Position: number, Value: number)
		if Position >= ChrRomBase and Position < WorkRamBase and buffer.readu8(Memory, Position) ~= Value then
			Cart.ChrVersion += 1
		end
		buffer.writeu8(Memory, Position, Value)
	end

	function Cart.InternalWriteVram(Address: number, Value: number)
		const Base = ChrWritable[bit32.rshift(Address, 8)]

		if Base >= 0 then
			Cart.WriteVramPage(Base + Address % 0x100, Value)
		end
	end

	-- MesenCE's DebugReadVram (no side effects, ignores custom VRAM reads)
	function Cart.DebugReadVram(Address: number): number
		return Cart.InternalReadVram(Address % 0x4000)
	end

	Cart.Info = Info
	Cart.Memory = Memory
	Cart.PrgRomBase = PrgRomBase
	Cart.ChrRomBase = ChrRomBase
	Cart.ChrRamBase = ChrRamBase
	Cart.WorkRamBase = WorkRamBase
	Cart.SaveRamBase = SaveRamBase
	Cart.MapperRamBase = MapperRamBase
	Cart.NametableBase = NametableBase
	Cart.ScratchBase = ScratchBase
	Cart.PrgSize = PrgSize
	Cart.ChrRomSize = ChrRomSize
	Cart.ChrRamSize = ChrRamSize
	Cart.WorkRamSize = WorkRamSize
	Cart.SaveRamSize = SaveRamSize
	Cart.MapperRamSize = MapperRamSize
	Cart.NametableCount = NametableCount
	Cart.HasDefaultWorkRam = HasDefaultWorkRam
	Cart.InternalRamSize = Config.InternalRamSize or 0x800
	Cart.PrgPage = PrgPage
	Cart.PrgReadable = PrgReadable
	Cart.PrgWritable = PrgWritable
	Cart.PrgDirect = PrgDirect
	Cart.ChrPage = ChrPage
	Cart.ChrReadable = ChrReadable
	Cart.ChrWritable = ChrWritable
	Cart.SetIrqSource = Env.SetIrqSource
	Cart.ClearIrqSource = Env.ClearIrqSource
	Cart.HasIrqSource = Env.HasIrqSource
	Cart.GetCycleCount = Env.GetCycleCount
	Cart.GetPpuCycleCount = Env.GetPpuCycleCount
	Cart.GetPpuDotClock = PpuNotConnected
	Cart.GetPpuFrameCycle = PpuNotConnected
	Cart.GetCycleAtPpuDot = Env.GetCycleAtPpuDot
	Cart.GetDotsUntilA12Rises = Env.GetDotsUntilA12Rises
	Cart.AddExpansionAudioDelta = Env.AddExpansionAudioDelta
	Cart.CpuClockRate = Env.CpuClockRate
	Cart.Region = Env.Region
	Cart.WriteCpuBus = Env.WriteCpuBus
	Cart.PeekInternalRam = Env.PeekInternalRam
	Cart.IsCpuWrite = Env.IsCpuWrite
	Cart.GetOpenBus = Env.GetOpenBus
	Cart.SetCpuRegisters = Env.SetCpuRegisters
	Cart.SetCpuIrqMask = Env.SetCpuIrqMask
	Cart.ClearInternalRam = Env.ClearInternalRam
	Cart.IsVsSubConsole = Env.IsVsSubConsole
	Cart.GetVsPrgChrSelectBit = Env.GetVsPrgChrSelectBit
	Cart.SyncPpu = PpuNotConnected
	Cart.SyncPpuForWrite = Env.SyncPpuForWrite
	Cart.System = Config.System or Info.System
	Cart.VsType = Config.VsType or Info.VsType
	Cart.SharedRamBase = if HasBattery then SaveRamBase else WorkRamBase
	Cart.SharedRamSize = if HasBattery then SaveRamSize else WorkRamSize

	function Cart.SetSharedRamAccess(HasAccess: boolean)
		if SaveRamSize == 0 and WorkRamSize == 0 then
			return
		end
		MapCpuSource(0x6000, 0x7FFF, Cart.SharedRamBase, 0, Cart.SharedRamSize, if HasAccess then Cartridge.ReadWrite else Cartridge.NoAccess)
	end

	Cart.AddRegisterRange(Config.RegisterStart or 0x8000, Config.RegisterEnd or 0xFFFF, Cartridge.RegisterAny)

	if ChrRomSize == 0 and ChrRamSize > 0 then
		Cart.SetPpuMemoryMapping(0x0000, 0x1FFF, 0, Cartridge.ChrRam)
	end

	-- Default work/save RAM at $6000-$7FFF
	if HasBattery and SaveRamSize > 0 then
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.SaveRam)
	elseif WorkRamSize > 0 then
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam)
	end

	Cart.SetMirroringType(Info.Mirroring)

	-- MesenCE's BaseMapper::LoadBattery/SaveBattery
	const DefaultBatteryRegions: { BatteryRegion } = {}

	if HasBattery and SaveRamSize > 0 then
		table.insert(DefaultBatteryRegions, { Source = Memory, Base = SaveRamBase, Size = SaveRamSize })
	end

	if HasChrBattery and ChrRamSize > 0 then
		table.insert(DefaultBatteryRegions, { Source = Memory, Base = ChrRamBase, Size = ChrRamSize })
	end

	Cart.Battery = Env.Battery
	Cart.DefaultBatteryRegions = DefaultBatteryRegions
	Cart.HasChrBattery = HasChrBattery

	Hooks = Mapper.Create(Cart)
	Cart.Hooks = Hooks
	Cart.UpdateReadHooks()

	const HandlesBattery = Config.HandlesBattery == true
	const BatteryRegions: { BatteryRegion } = if HandlesBattery then {} else Hooks.BatteryRegions or DefaultBatteryRegions

	if const Battery = Env.Battery then
		LoadBatteryRegions(Battery, BatteryRegions)
	end

	function Cart.GetBattery(): buffer?
		if HandlesBattery then
			const SaveBattery = Hooks.SaveBattery or error("a mapper that handles its battery needs SaveBattery")
			return SaveBattery()
		end

		return SaveBatteryRegions(BatteryRegions, Env.Battery)
	end

	const ReadRam = Hooks.ReadRam or Cart.InternalRead
	const WriteRam = Hooks.WriteRam or Cart.InternalWriteRam
	const ReadVram = Hooks.ReadVram

	-- CPU bus entry points for $4020-$FFFF
	Cart.Read = ReadRam
	Cart.Write = WriteRam

	-- PPU bus entry points
	Cart.ReadVram = ReadVram or Cart.InternalReadVram
	Cart.WriteVram = Hooks.WriteVram or Cart.InternalWriteVram
	Cart.VramAddressChange = Hooks.VramAddressChange
	Cart.VramHookA12Only = Config.VramHookA12Only == true
	Cart.CpuClock = Hooks.CpuClock
	Cart.ExtraReadAddresses = Config.ExtraReadAddresses or {}

	return Cart
end

return Cartridge
