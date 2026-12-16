--!optimize 2

--[[
	Differential mapper check: for every mapper id the factory resolves (or the ids given), builds synthetic
	ROMs (Tools/Fuzz/MakeRom.luau) in two layouts, runs the MesenCE oracle on each and compares the Luau
	core's per-frame hashes. "fds" instead runs synthetic Famicom Disk System disks (Tools/Fuzz/MakeDisk.luau,
	with Roms/disksys.rom), "rainbow" synthetic Rainbow ROMs (Tools/Fuzz/MakeRainbow.luau), "epsm" synthetic EPSM ROMs
	(Tools/Fuzz/MakeEpsmRom.luau, with a random ADPCM-A sample ROM) at NTSC, PAL and Dendy per seed, "nsf"
	synthetic NSF/NSFe files (Tools/Fuzz/MakeNsf.luau) over sound chip sets, banking, formats and regions, "vs"
	synthetic VS. System ROMs (Tools/Fuzz/MakeVsRom.luau): each protection type, PPU model and DualSystem layout,
	every other one with random controller input (Tools/Fuzz/MakeInputMovie.luau), "studybox" synthetic StudyBox
	BIOS and tapes (Tools/Fuzz/MakeStudyBox.luau) over tape audio formats and rates (seeks take about 100
	frames each: run with more frames).
	ROMs and manifests go to Tests/out/fuzz.

	Usage: lute run Tools/Fuzz/Run.luau [id ... | fds | rainbow | epsm | nsf | vs | studybox | input | system] [--frames N] [--save-state <frame>] [--seeds N] [--shard <index>/<count>]
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const ResolveMapper = require("@Core/Mappers")
const LoadRom = require("@Core/RomLoader")
const Manifest = require("@Tools/Manifest")
const Paths = require("@Tools/Paths")
const RunCase = require("@Tools/RunCase")
const MakeDisk = require("./MakeDisk")
const MakeEpsmRom = require("./MakeEpsmRom")
const MakeInputMovie = require("./MakeInputMovie")
const MakeInputRom = require("./MakeInputRom")
const MakeNsf = require("./MakeNsf")
const MakeRainbow = require("./MakeRainbow")
const MakeRom = require("./MakeRom")
const MakeStudyBox = require("./MakeStudyBox")
const MakeVsRom = require("./MakeVsRom")

const OutputFolder = "Tests/out/fuzz"
const HighestMapperId = 4095
const FdsBiosPath = "Roms/disksys.rom"
const FdsDiskSeeds = { 1, 2, 3, 4 }
const RainbowSeeds = { 1, 2 }
const EpsmRegions = { "ntsc", "pal", "dendy" }
-- Mappers the generic layouts cannot check. 99: MesenCE's VsSystem casts the plain control manager of a
-- non-VS image to VsControlManager and reads its PRG/CHR select bit past the object (undefined; the "vs" mode
-- covers mapper 99 on VS images)
const GenericLayoutExcluded = { [99] = true }

-- NSF sound chip sets: none, each chip, VRC6+FDS+Namco, VRC7+MMC5+Sunsoft, all
const NsfChipSets = { 0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x15, 0x2A, 0x3F }

-- VS. System cases: PRG/CHR sizes, header, VS type (0 default, 1 RBI, 2 TKO, 3 Super Xevious, 4 Ice Climber,
-- 5 DualSystem, 6 Raid on Bungeling Bay), NES 2.0 PPU type nibble, input type (5 swapped), work RAM and region
const VsCases = {
	{ PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = true, VsType = 0, PpuModel = 0, InputType = 0, WorkRamShift = 7 },
	{ PrgSize = 0xC000, ChrSize = 0x4000, Nes20 = true, VsType = 0, PpuModel = 2, InputType = 5, WorkRamShift = 5 },
	{ PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = true, VsType = 1, PpuModel = 3, InputType = 0, WorkRamShift = 7 },
	{ PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = true, VsType = 2, PpuModel = 8, InputType = 0, WorkRamShift = 7 },
	{ PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = true, VsType = 3, PpuModel = 10, InputType = 0, WorkRamShift = 7 },
	{ PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = true, VsType = 4, PpuModel = 12, InputType = 5, WorkRamShift = 7 },
	{ PrgSize = 0xC000, ChrSize = 0x4000, Nes20 = true, VsType = 6, PpuModel = 1, InputType = 0, WorkRamShift = 7 },
	{ PrgSize = 0x10000, ChrSize = 0x8000, Nes20 = false, VsType = 0, PpuModel = 0, InputType = 0, WorkRamShift = 0 },
	{ PrgSize = 0x10000, ChrSize = 0x8000, Nes20 = true, VsType = 5, PpuModel = 0, InputType = 0, WorkRamShift = 5 },
	{ PrgSize = 0x10000, ChrSize = 0x8000, Nes20 = true, VsType = 5, PpuModel = 9, InputType = 5, WorkRamShift = 7, HasBattery = true },
	{ PrgSize = 0xC000, ChrSize = 0x8000, Nes20 = true, VsType = 5, PpuModel = 0, InputType = 0, WorkRamShift = 5 },
	{ PrgSize = 0x10000, ChrSize = 0x8000, Nes20 = true, VsType = 5, PpuModel = 0, InputType = 0, WorkRamShift = 5, Region = "pal" },
}

type CheckOptions = {
	FdsBios: buffer?,
	StudyBoxBios: buffer?,
	EpsmAdpcmRom: buffer?,
	-- "ntsc", "pal" or "dendy" (default: from the image)
	Region: string?,
	Movie: buffer?,
}

const function ReadFile(Path: string): string
	const Handle = Fs.open(Path, "r")
	const Contents = Fs.read(Handle)
	Fs.close(Handle)
	return Contents
end

const function WriteFile(Path: string, Contents: buffer)
	const Handle = Fs.open(Path, "w")
	Fs.write(Handle, buffer.tostring(Contents))
	Fs.close(Handle)
end

-- Ids the factory resolves for a plain NES 2.0 cartridge with CHR ROM (submapper 0)
const function RegisteredIds(): { number }
	const Ids: { number } = {}
	for Id = 0, HighestMapperId do
		if GenericLayoutExcluded[Id] then
			continue
		end
		const Info = LoadRom(MakeRom.Make({ MapperId = Id, SubMapperId = 0, PrgSize = 0x4000, ChrRomSize = 0x2000, ChrRamSize = 0, HasBattery = false, Vertical = false, Seed = 1 }))
		const Resolved, Mapper = pcall(ResolveMapper, Info)
		if Resolved and Mapper ~= nil then
			table.insert(Ids, Id)
		end
	end
	return Ids
end

const Arguments = Process.args
local Frames = 240
local ShardIndex = 1
local ShardCount = 1
local Ids: { number } = {}
local RunDisks = false
local RunRainbow = false
local RunEpsm = false
local RunNsf = false
local RunVs = false
local RunStudyBox = false
local RunInput = false
local RunSystem = false
local EpsmSeedCount = 4
local SaveStateAt: number? = nil
local ArgumentIndex = 2
while ArgumentIndex <= #Arguments do
	const Argument = Arguments[ArgumentIndex]
	if Argument == "--frames" then
		ArgumentIndex += 1
		Frames = tonumber(Arguments[ArgumentIndex]) or error("--frames expects a number")
	elseif Argument == "--shard" then
		ArgumentIndex += 1
		const Index, Count = string.match(Arguments[ArgumentIndex], "^(%d+)/(%d+)$")
		ShardIndex = tonumber(Index) or error("--shard expects <index>/<count>")
		ShardCount = tonumber(Count) :: number
	elseif Argument == "fds" then
		RunDisks = true
	elseif Argument == "rainbow" then
		RunRainbow = true
	elseif Argument == "epsm" then
		RunEpsm = true
	elseif Argument == "nsf" then
		RunNsf = true
	elseif Argument == "vs" then
		RunVs = true
	elseif Argument == "studybox" then
		RunStudyBox = true
	elseif Argument == "input" then
		RunInput = true
	elseif Argument == "system" then
		RunSystem = true
	elseif Argument == "--seeds" then
		ArgumentIndex += 1
		EpsmSeedCount = tonumber(Arguments[ArgumentIndex]) or error("--seeds expects a number")
	elseif Argument == "--save-state" then
		ArgumentIndex += 1
		SaveStateAt = tonumber(Arguments[ArgumentIndex]) or error("--save-state expects a frame number")
	else
		table.insert(Ids, tonumber(Argument) or error(`bad mapper id {Argument}`))
	end
	ArgumentIndex += 1
end
if #Ids == 0 and not RunDisks and not RunRainbow and not RunEpsm and not RunNsf and not RunVs and not RunStudyBox and not RunInput and not RunSystem then
	Ids = RegisteredIds()
end

if not Fs.exists(OutputFolder) then
	Fs.mkdir(OutputFolder)
end

const Layouts = {
	{ Suffix = "A", PrgSize = 0x80000, ChrRomSize = 0x40000, ChrRamSize = 0, HasBattery = false, Vertical = true, SeedFactor = 7 },
	{ Suffix = "B", PrgSize = 0x20000, ChrRomSize = 0, ChrRamSize = 0x2000, HasBattery = true, Vertical = false, SeedFactor = 13 },
}

-- Rainbow flash chip sizes: 1 MB PRG (S29AL008) with 2 MB CHR (S29AL016), and 512 KB PRG with CHR RAM
const RainbowLayouts = {
	{ Suffix = "A", PrgSize = 0x100000, ChrRomSize = 0x200000, ChrRamSize = 0, HasBattery = false, Vertical = true },
	{ Suffix = "B", PrgSize = 0x80000, ChrRomSize = 0, ChrRamSize = 0x2000, HasBattery = true, Vertical = false },
}

local Passed = 0
local Failed = 0
local Selected = 0

-- Runs the oracle and the Luau core on one image and reports the comparison
const function Check(Name: string, Image: buffer, Extension: string, Options: CheckOptions)
	const ImagePath = `{OutputFolder}/{Name}.{Extension}`
	const ManifestPath = `{OutputFolder}/{Name}.txt`
	WriteFile(ImagePath, Image)

	const Arguments = { Paths.Oracle, ImagePath, ManifestPath, "--frames", tostring(Frames) }
	if Options.FdsBios then
		table.insert(Arguments, "--fds-bios")
		table.insert(Arguments, FdsBiosPath)
	end
	if Options.StudyBoxBios then
		const BiosPath = `{OutputFolder}/{Name}.bios`
		WriteFile(BiosPath, Options.StudyBoxBios)
		table.insert(Arguments, "--studybox-bios")
		table.insert(Arguments, BiosPath)
	end
	if Options.EpsmAdpcmRom then
		const AdpcmPath = `{OutputFolder}/{Name}.adpcm`
		WriteFile(AdpcmPath, Options.EpsmAdpcmRom)
		table.insert(Arguments, "--epsm-adpcm-rom")
		table.insert(Arguments, AdpcmPath)
	end
	const Region = Options.Region
	if Region then
		table.insert(Arguments, "--region")
		table.insert(Arguments, Region)
	end
	if Options.Movie then
		const MoviePath = `{OutputFolder}/{Name}.movie`
		WriteFile(MoviePath, Options.Movie)
		table.insert(Arguments, "--movie")
		table.insert(Arguments, MoviePath)
	end
	const Oracle = Process.run(Arguments)
	if Oracle.exitcode ~= 0 then
		Failed += 1
		print(`ORACLE {Name}: {Oracle.stderr}`)
		return
	end

	const Ran, Result = pcall(RunCase, Image, Manifest.Parse(ReadFile(ManifestPath)), {
		FileName = `{Name}.{Extension}`,
		FdsBios = Options.FdsBios,
		StudyBoxBios = Options.StudyBoxBios,
		EpsmAdpcmRom = Options.EpsmAdpcmRom,
		Region = if Region then `{string.upper(string.sub(Region, 1, 1))}{string.sub(Region, 2)}` else nil,
		Movie = Options.Movie,
		Frames = Frames,
		SaveStateAt = SaveStateAt,
	})
	if not Ran then
		Failed += 1
		print(`ERROR {Name}: {Result}`)
	elseif #(Result :: { string }) == 0 then
		Passed += 1
		print(`PASS {Name}`)
	else
		Failed += 1
		print(`FAIL {Name}: {table.concat(Result :: { string }, " ")}`)
	end
end

if RunDisks then
	const FdsBios = buffer.fromstring(ReadFile(FdsBiosPath))
	for _, Seed in FdsDiskSeeds do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			Check(`Fds{Seed}`, MakeDisk(Seed), "fds", { FdsBios = FdsBios })
		end
	end
end

if RunRainbow then
	for _, Seed in RainbowSeeds do
		for _, Layout in RainbowLayouts do
			Selected += 1
			if (Selected - 1) % ShardCount + 1 == ShardIndex then
				Check(`Rainbow{Seed}{Layout.Suffix}`, MakeRainbow({
					MapperId = 682,
					SubMapperId = 0,
					PrgSize = Layout.PrgSize,
					ChrRomSize = Layout.ChrRomSize,
					ChrRamSize = Layout.ChrRamSize,
					HasBattery = Layout.HasBattery,
					Vertical = Layout.Vertical,
					Seed = Seed * 7919,
				}), "nes", {})
			end
		end
	end
end

if RunEpsm then
	for Seed = 1, EpsmSeedCount do
		for _, Region in EpsmRegions do
			Selected += 1
			if (Selected - 1) % ShardCount + 1 == ShardIndex then
				Check(`Epsm{Seed}{Region}`, MakeEpsmRom.Make(Seed), "nes", { EpsmAdpcmRom = MakeEpsmRom.MakeAdpcmRom(Seed), Region = Region })
			end
		end
	end
end

-- Each chip set with its banking, format and region cycling: header flags NTSC, PAL (picked from the
-- header) or both with Dendy forced
if RunNsf then
	for Index, Chips in NsfChipSets do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			const Nsfe = Index % 2 == 0
			const Flags = Index % 3
			Check(`Nsf{Index}`, MakeNsf({
				Seed = Index * 104729,
				SoundChips = Chips,
				Banked = Index % 4 >= 2,
				Nsfe = Nsfe,
				Flags = Flags,
				Crash = Index % 4 == 1,
			}), if Nsfe then "nsfe" else "nsf", { Region = if Flags == 2 then "dendy" else nil })
		end
	end
end

if RunVs then
	for Index, Case in VsCases do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			Check(`Vs{Index}`, MakeVsRom({
				Seed = Index * 7919,
				PrgSize = Case.PrgSize,
				ChrSize = Case.ChrSize,
				Nes20 = Case.Nes20,
				VsType = Case.VsType,
				PpuModel = Case.PpuModel,
				InputType = Case.InputType,
				WorkRamShift = Case.WorkRamShift,
				HasBattery = Case.HasBattery == true,
			}), "nes", { Region = Case.Region, Movie = if Index % 2 == 0 then MakeInputMovie(Index, Frames + 1) else nil })
		end
	end
end

-- StudyBox tapes: page count, tape audio (usable 16-bit WAV, unusable 8-bit WAV, none), its rate and region
const StudyBoxCases = {
	{ PageCount = 4, AudioKind = "wav16", SampleRate = 44100 },
	{ PageCount = 6, AudioKind = "wav16", SampleRate = 22050 },
	{ PageCount = 3, AudioKind = "wav8", SampleRate = 32000 },
	{ PageCount = 5, AudioKind = "none", SampleRate = 44100 },
	{ PageCount = 4, AudioKind = "wav16", SampleRate = 48000, Region = "pal" },
}

if RunStudyBox then
	for Index, Case in StudyBoxCases do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			const Bios, Tape = MakeStudyBox({
				Seed = Index * 6151,
				PageCount = Case.PageCount,
				AudioKind = Case.AudioKind,
				SampleRate = Case.SampleRate,
			})
			Check(`StudyBox{Index}`, Tape, "studybox", { StudyBoxBios = Bios, Region = Case.Region })
		end
	end
end

for _, Id in Ids do
	for _, Layout in Layouts do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 ~= ShardIndex then
			continue
		end

		Check(`M{Id}{Layout.Suffix}`, MakeRom.Make({
			MapperId = Id,
			SubMapperId = 0,
			PrgSize = Layout.PrgSize,
			ChrRomSize = Layout.ChrRomSize,
			ChrRamSize = Layout.ChrRamSize,
			HasBattery = Layout.HasBattery,
			Vertical = Layout.Vertical,
			Seed = Id * Layout.SeedFactor + 1,
		}), "nes", {})
	end
end

-- Input devices: port 1, port 2 and expansion port devices of a random movie, region; Vs runs a VS. System
-- ROM (its Zappers are the VS Zapper)
const InputCases = {
	{ Devices = { "Controller", "Controller" } },
	{ Devices = { "FourScore" } },
	{ Devices = { "Controller", "Zapper" } },
	{ Devices = { "Zapper", "Arkanoid" } },
	{ Devices = { "Controller", "Controller", "Zapper" } },
	{ Devices = { "Controller", "None", "Arkanoid" } },
	{ Devices = { "Arkanoid", "Zapper" }, Region = "pal" },
	{ Devices = { "Zapper", "Controller" }, Vs = true },
	{ Devices = { "None", "Zapper" }, Region = "dendy" },
}

if RunInput then
	for Index, Case in InputCases do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			const Rom = if Case.Vs
				then MakeVsRom({ Seed = Index * 3571, PrgSize = 0x8000, ChrSize = 0x4000, Nes20 = false, VsType = 0, PpuModel = 0, InputType = 0, WorkRamShift = 0, HasBattery = false })
				else MakeInputRom(Index * 3571)
			Check(`Input{Index}`, Rom, "nes", { Region = Case.Region, Movie = MakeInputMovie(Index * 31, Frames + 1, { Devices = Case.Devices }) })
		end
	end
end

-- Resets and power cycles from the movie (rows: 1 reset, 2 power cycle) on battery-backed mapper layouts (the
-- battery and flash-saved ROM survive power cycles), the input ROM, a VS DualSystem and an EPSM ROM
const SystemRows = { [30] = 1, [70] = 2, [71] = 1, [120] = 2, [180] = 1, [181] = 2 }
const SystemMapperIds = { 0, 1, 4, 5, 7, 16, 19, 24, 30, 69, 85, 111, 159, 682 }

if RunSystem then
	const function SystemMovie(Seed: number, Devices: { string }?): buffer
		return MakeInputMovie(Seed, Frames + 1, { Devices = Devices, SystemRows = SystemRows })
	end

	for _, Id in SystemMapperIds do
		Selected += 1
		if (Selected - 1) % ShardCount + 1 == ShardIndex then
			const Layout = Layouts[2]
			Check(`System{Id}`, MakeRom.Make({
				MapperId = Id,
				SubMapperId = 0,
				PrgSize = Layout.PrgSize,
				ChrRomSize = Layout.ChrRomSize,
				ChrRamSize = Layout.ChrRamSize,
				HasBattery = true,
				Vertical = Layout.Vertical,
				Seed = Id * Layout.SeedFactor + 1,
			}), "nes", { Movie = SystemMovie(Id) })
		end
	end

	Selected += 1
	if (Selected - 1) % ShardCount + 1 == ShardIndex then
		Check("SystemInput", MakeInputRom(77), "nes", { Movie = SystemMovie(78, { "Zapper", "Arkanoid" }) })
	end

	Selected += 1
	if (Selected - 1) % ShardCount + 1 == ShardIndex then
		Check("SystemVs", MakeVsRom({ Seed = 79, PrgSize = 0x10000, ChrSize = 0x8000, Nes20 = true, VsType = 5, PpuModel = 0, InputType = 0, WorkRamShift = 5, HasBattery = true }), "nes", { Movie = SystemMovie(80) })
	end

	Selected += 1
	if (Selected - 1) % ShardCount + 1 == ShardIndex then
		Check("SystemEpsm", MakeEpsmRom.Make(81), "nes", { EpsmAdpcmRom = MakeEpsmRom.MakeAdpcmRom(81), Movie = SystemMovie(82) })
	end
end

print(`{Passed} passed, {Failed} failed`)
