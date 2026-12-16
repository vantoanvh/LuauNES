--!optimize 2

--[[
	Parses a ROM image into cartridge data, following MesenCE's RomLoader, iNesLoader, NesHeader,
	GameDatabase (iNES 1.0 headers are corrected from the database by PRG+CHR CRC32), UnifLoader and
	FdsLoader (disk images: no PRG until the console supplies the BIOS).

	Design Notes
		Mirroring: 0 horizontal, 1 vertical, 2 screen A only, 3 screen B only, 4 four screens.
		Bus conflicts: 0 default (mapper decides), 1 yes, 2 no.
		Sizes of -1 mean "not specified" (iNES 1.0 without database data), as in MesenCE.
]]

const Crc32 = require("./Crc32")
const FdsDisk = require("./FdsDisk")
const FindGame = require("./GameDatabase")
const LoadNsfFile = require("./NsfFile")
const LoadStudyBoxTape = require("./StudyBoxTape")
const UnifBoards = require("./UnifBoards")

const HeaderSize = 16
const TrainerSize = 512
const InputTypeCount = 0x51

export type RomInfo = {
	MapperId: number,
	SubMapperId: number,
	Mirroring: number,
	HasBattery: boolean,
	HasTrainer: boolean,
	HasEpsm: boolean,
	System: string,
	VsType: number,
	VsPpuModel: number,
	InputType: number,
	BusConflicts: number,
	IsNes20: boolean,
	IsInDatabase: boolean,
	Board: string,
	Chip: string,
	ChrRamSize: number,
	SaveChrRamSize: number,
	WorkRamSize: number,
	SaveRamSize: number,
	-- The NES 2.0 header's and the database's RAM sizes as given (-1 / 0 when absent), for mappers that size
	-- their RAM themselves (MMC5)
	HeaderWorkRamSize: number,
	HeaderSaveRamSize: number,
	-- The raw iNES header byte 6 (0 for UNIF), read by some mappers for their mirroring
	HeaderByte6: number,
	DatabaseWorkRamSize: number,
	DatabaseSaveRamSize: number,
	Prg: buffer,
	Chr: buffer,
	Trainer: buffer?,
	PrgChrCrc32: number,
	PrgCrc32: number,
	-- Famicom Disk System disk sides (MapperId 65535)
	Disk: FdsDisk.Disk?,
	-- NSF/NSFe header (MapperId 65534)
	Nsf: LoadNsfFile.Nsf?,
	-- StudyBox tape (MapperId 65533)
	StudyBox: LoadStudyBoxTape.Tape?,
}

const VsPpuModels = { [0] = 1, 1, 2, 3, 4, 5, 1, 1, 6, 7, 8, 9, 10 }

const function GetHeaderVersion(Byte7: number): string
	const Marker = bit32.band(Byte7, 0x0C)
	if Marker == 0x08 then
		return "Nes2"
	elseif Marker == 0x00 then
		return "iNes"
	end
	return "OldiNes"
end

const function GetNesSystem(Version: string, Byte9: number, Byte12: number): string
	if Version == "Nes2" then
		const Timing = Byte12 % 0x4
		if Timing == 1 then
			return "NesPal"
		elseif Timing == 3 then
			return "Dendy"
		end
		return "NesNtsc"
	elseif Version == "iNes" then
		return if bit32.btest(Byte9, 0x01) then "NesPal" else "Unknown"
	end
	return "Unknown"
end

const function GetSystem(Version: string, Byte7: number, Byte9: number, Byte12: number, Byte13: number): string
	if Version == "Nes2" then
		const Console = Byte7 % 0x4
		if Console == 1 then
			return "VsSystem"
		elseif Console == 2 then
			return "Playchoice"
		elseif Console == 3 then
			const Extended = Byte13 % 0x10
			if Extended == 0x1 then
				return "VsSystem"
			elseif Extended == 0x2 then
				return "Playchoice"
			elseif Extended == 0xC then
				return "FamicomNetworkSystem"
			elseif Extended ~= 0x0 and Extended ~= 0x4 then
				return "NesNtsc"
			end
		end
	elseif Version == "iNes" then
		if bit32.btest(Byte7, 0x01) then
			return "VsSystem"
		elseif bit32.btest(Byte7, 0x02) then
			return "Playchoice"
		end
	end
	return GetNesSystem(Version, Byte9, Byte12)
end

-- MesenCE's NES 2.0 exponent-multiplier size form
const function GetSizeValue(Exponent: number, Multiplier: number): number
	return (Multiplier * 2 + 1) * 2 ^ math.min(Exponent, 60)
end

const function GetRamSize(Shift: number): number
	return if Shift == 0 then 0 else 128 * 2 ^ (Shift - 1)
end

const function GetDatabaseSystem(System: string): string
	if System == "NesPal" or System == "Famicom" or System == "VsSystem" or System == "Dendy" or System == "Playchoice" then
		return System
	end
	return "NesNtsc"
end

const function GetBusConflicts(Setting: string): number
	if Setting == "Y" then
		return 1
	elseif Setting == "N" then
		return 2
	end
	return 0
end

-- Applies MesenCE's GameDatabase::UpdateRomData
const function ApplyDatabase(Info: RomInfo, Entry: FindGame.Entry)
	Info.IsInDatabase = true
	Info.MapperId = Entry.MapperId
	Info.System = GetDatabaseSystem(Entry.System)
	if Info.System == "VsSystem" then
		Info.VsType = Entry.VsType
		Info.VsPpuModel = Entry.PpuModel
	end
	Info.InputType = Entry.InputType
	Info.SubMapperId = tonumber(Entry.SubMapper) or 0
	Info.BusConflicts = GetBusConflicts(Entry.BusConflicts)
	Info.Board = Entry.Board
	Info.Chip = Entry.Chip
	Info.DatabaseWorkRamSize = Entry.WorkRamSize
	Info.DatabaseSaveRamSize = Entry.SaveRamSize

	const IsValidated = Entry.SubMapper ~= ""
	if IsValidated or Entry.ChrRamSize > 0 then
		Info.ChrRamSize = Entry.ChrRamSize
	end
	if IsValidated or Entry.WorkRamSize > 0 then
		Info.WorkRamSize = Entry.WorkRamSize
	end
	if IsValidated or Entry.SaveRamSize > 0 then
		Info.SaveRamSize = Entry.SaveRamSize
	end

	if IsValidated then
		Info.HasBattery = Entry.HasBattery
	else
		Info.HasBattery = Info.HasBattery or Entry.HasBattery
	end

	const MirroringCode = string.sub(Entry.Mirroring, 1, 1)
	if MirroringCode == "h" then
		Info.Mirroring = 0
	elseif MirroringCode == "v" then
		Info.Mirroring = 1
	elseif MirroringCode == "4" then
		Info.Mirroring = 4
	elseif MirroringCode == "0" then
		Info.Mirroring = 2
	elseif MirroringCode == "1" then
		Info.Mirroring = 3
	end
end

-- Region from the file name, used by MesenCE when the header leaves the system unknown
const function GetSystemFromFileName(FileName: string): string
	const Name = string.lower(FileName)
	for _, Tag in { "(e)", "(australia)", "(europe)", "(germany)", "(spain)" } do
		if string.find(Name, Tag, 1, true) then
			return "NesPal"
		end
	end
	if string.find(Name, "(vs)", 1, true) then
		return "VsSystem"
	end
	return "NesNtsc"
end

const function LoadINes(File: buffer): RomInfo
	const Size = buffer.len(File)
	const Byte6 = buffer.readu8(File, 6)
	const Byte7 = buffer.readu8(File, 7)
	const Byte8 = buffer.readu8(File, 8)
	const Byte9 = buffer.readu8(File, 9)
	const Byte10 = buffer.readu8(File, 10)
	const Byte11 = buffer.readu8(File, 11)
	const Byte12 = buffer.readu8(File, 12)
	const Byte13 = buffer.readu8(File, 13)
	const Byte15 = buffer.readu8(File, 15)
	const PrgCount = buffer.readu8(File, 4)
	const ChrCount = buffer.readu8(File, 5)
	const Version = GetHeaderVersion(Byte7)
	const IsNes20 = Version == "Nes2"

	local MapperId = bit32.rshift(Byte6, 4)
	if IsNes20 then
		MapperId = bit32.bor(bit32.lshift(Byte8 % 0x10, 8), bit32.band(Byte7, 0xF0), MapperId)
	elseif Version == "iNes" then
		MapperId = bit32.bor(bit32.band(Byte7, 0xF0), MapperId)
	end

	const Mirroring = if bit32.btest(Byte6, 0x08) then 4 elseif bit32.btest(Byte6, 0x01) then 1 else 0
	const System = GetSystem(Version, Byte7, Byte9, Byte12, Byte13)
	const VsType = if IsNes20 and bit32.rshift(Byte13, 4) <= 6 then bit32.rshift(Byte13, 4) else 0
	const InputType = if IsNes20 and Byte15 < InputTypeCount then Byte15 else 0

	const Info = {
		MapperId = MapperId,
		SubMapperId = if IsNes20 then bit32.rshift(Byte8, 4) else 0,
		Mirroring = Mirroring,
		HasBattery = bit32.btest(Byte6, 0x02),
		HasTrainer = bit32.btest(Byte6, 0x04),
		HasEpsm = IsNes20 and Byte7 % 0x4 == 0x03 and Byte13 % 0x10 == 0x04,
		System = System,
		VsType = VsType,
		VsPpuModel = if IsNes20 then VsPpuModels[Byte13 % 0x10] or 1 else 1,
		InputType = InputType,
		BusConflicts = 0,
		IsNes20 = IsNes20,
		IsInDatabase = false,
		Board = "",
		Chip = "",
		ChrRamSize = if IsNes20 then GetRamSize(Byte11 % 0x10) else -1,
		SaveChrRamSize = if IsNes20 then GetRamSize(bit32.rshift(Byte11, 4)) else -1,
		WorkRamSize = if IsNes20 then GetRamSize(Byte10 % 0x10) else -1,
		SaveRamSize = if IsNes20 then GetRamSize(bit32.rshift(Byte10, 4)) else -1,
		HeaderWorkRamSize = if IsNes20 then GetRamSize(Byte10 % 0x10) else -1,
		HeaderSaveRamSize = if IsNes20 then GetRamSize(bit32.rshift(Byte10, 4)) else -1,
		HeaderByte6 = Byte6,
		DatabaseWorkRamSize = 0,
		DatabaseSaveRamSize = 0,
		Prg = buffer.create(0),
		Chr = buffer.create(0),
		Trainer = nil,
		PrgChrCrc32 = 0,
		PrgCrc32 = 0,
	}

	local Offset = HeaderSize
	if Info.HasTrainer then
		if Size - Offset < TrainerSize then
			error("invalid iNES file: trainer is truncated")
		end
		const Trainer = buffer.create(TrainerSize)
		buffer.copy(Trainer, 0, File, Offset, TrainerSize)
		Info.Trainer = Trainer
		Offset += TrainerSize
	end

	const DataSize = Size - Offset
	Info.PrgChrCrc32 = Crc32(File, Offset, DataSize)

	local PrgSize: number
	local ChrSize: number
	const Entry = FindGame(Info.PrgChrCrc32)
	if not IsNes20 and Entry then
		PrgSize = Entry.PrgRomSize
		ChrSize = Entry.ChrRomSize
	elseif IsNes20 then
		PrgSize = if Byte9 % 0x10 == 0x0F then GetSizeValue(bit32.rshift(PrgCount, 2), PrgCount % 0x4) else bit32.bor(bit32.lshift(Byte9 % 0x10, 8), PrgCount) * 0x4000
		ChrSize = if bit32.band(Byte9, 0xF0) == 0xF0 then GetSizeValue(bit32.rshift(ChrCount, 2), ChrCount % 0x4) else bit32.bor(bit32.lshift(bit32.band(Byte9, 0xF0), 4), ChrCount) * 0x2000
	else
		PrgSize = if PrgCount == 0 then 256 * 0x4000 else PrgCount * 0x4000
		ChrSize = ChrCount * 0x2000
	end

	if PrgSize == 0 then
		error("invalid iNES file: PRG size is 0")
	elseif PrgSize + ChrSize > DataSize then
		error("invalid iNES file: file length does not match header information")
	end

	Info.PrgCrc32 = Crc32(File, Offset, PrgSize)

	-- PRG is mirrored up to at least 256 bytes (mapper code requires it)
	const Prg = buffer.create(math.max(PrgSize, 256))
	buffer.copy(Prg, 0, File, Offset, PrgSize)
	local Filled = PrgSize
	while Filled < 256 do
		const Count = math.min(PrgSize, 256 - Filled)
		buffer.copy(Prg, Filled, File, Offset, Count)
		Filled += Count
	end
	Info.Prg = Prg

	const Chr = buffer.create(ChrSize)
	buffer.copy(Chr, 0, File, Offset + PrgSize, ChrSize)
	Info.Chr = Chr

	if not IsNes20 and Entry then
		ApplyDatabase(Info, Entry)
	end

	if Info.System == "FamicomNetworkSystem" then
		-- MesenCE's dedicated mapper id for the Famicom Network System
		Info.MapperId = 65532
	end

	return Info
end

-- MesenCE's UnifLoader::GetMapperID: the board name without its maker prefix
const function GetUnifMapperId(Name: string): number
	local Board = Name
	const Prefix = string.sub(Name, 1, 4)
	if Prefix == "NES-" or Prefix == "UNL-" or Prefix == "HVC-" or Prefix == "BTL-" or Prefix == "BMC-" then
		Board = string.sub(Name, 5)
	end
	return UnifBoards.Mappings[Board] or UnifBoards.Boards.UnknownBoard
end

const UnifMirroring = { [0] = 0, 1, 2, 3, 4 }

-- MesenCE's UnifLoader::LoadRom: chunks after the 32-byte header, PRGn/CHRn chunks joined in order 0-F
const function LoadUnif(File: buffer): RomInfo
	const Size = buffer.len(File)
	const PrgChunks: { [number]: buffer } = {}
	const ChrChunks: { [number]: buffer } = {}
	local MapperName = ""
	local MapperId = 0
	local System = "Unknown"
	local Mirroring = 0
	local HasBattery = false

	local Offset = 32
	while Offset + 8 <= Size do
		const FourCC = buffer.readstring(File, Offset, 4)
		const Length = buffer.readu32(File, Offset + 4)
		Offset += 8
		const ChunkEnd = Offset + Length
		if ChunkEnd > Size then
			break
		end

		const Kind = string.sub(FourCC, 1, 3)
		if FourCC == "MAPR" then
			-- Up to a NUL or the chunk end, spaces dropped
			const Characters: { string } = {}
			for Position = Offset, ChunkEnd - 1 do
				const Byte = buffer.readu8(File, Position)
				if Byte == 0 then
					break
				end
				if Byte ~= 0x20 then
					table.insert(Characters, string.char(Byte))
				end
			end
			MapperName = table.concat(Characters)
			if MapperName == "" then
				error("invalid UNIF file: empty board name")
			end
			MapperId = GetUnifMapperId(MapperName)
		elseif Kind == "PRG" or Kind == "CHR" then
			const Chunk = buffer.create(Length)
			buffer.copy(Chunk, 0, File, Offset, Length)
			const Number = tonumber(string.sub(FourCC, 4, 4), 16) or 0
			if Kind == "PRG" then
				PrgChunks[Number] = Chunk
			else
				ChrChunks[Number] = Chunk
			end
		elseif FourCC == "TVCI" then
			System = if buffer.readu8(File, Offset) == 1 then "NesPal" else "NesNtsc"
		elseif FourCC == "BATR" then
			HasBattery = buffer.readu8(File, Offset) > 0
		elseif FourCC == "MIRR" then
			Mirroring = UnifMirroring[buffer.readu8(File, Offset)] or 0
		end
		Offset = ChunkEnd
	end

	const function Join(Chunks: { [number]: buffer }): buffer
		local Total = 0
		for Number = 0, 15 do
			if const Chunk = Chunks[Number] then
				Total += buffer.len(Chunk)
			end
		end
		const Joined = buffer.create(Total)
		local Position = 0
		for Number = 0, 15 do
			if const Chunk = Chunks[Number] then
				buffer.copy(Joined, Position, Chunk)
				Position += buffer.len(Chunk)
			end
		end
		return Joined
	end

	const Prg = Join(PrgChunks)
	const Chr = Join(ChrChunks)
	if buffer.len(Prg) == 0 or MapperName == "" then
		error("invalid UNIF file: no PRG data or board name")
	end

	const Full = buffer.create(buffer.len(Prg) + buffer.len(Chr))
	buffer.copy(Full, 0, Prg)
	buffer.copy(Full, buffer.len(Prg), Chr)

	const Info = {
		MapperId = MapperId,
		SubMapperId = 0,
		Mirroring = Mirroring,
		HasBattery = HasBattery,
		HasTrainer = false,
		HasEpsm = false,
		System = System,
		VsType = 0,
		VsPpuModel = 1,
		InputType = 0,
		BusConflicts = 0,
		IsNes20 = false,
		IsInDatabase = false,
		Board = "",
		Chip = "",
		ChrRamSize = -1,
		SaveChrRamSize = -1,
		WorkRamSize = -1,
		SaveRamSize = -1,
		HeaderWorkRamSize = -1,
		HeaderSaveRamSize = -1,
		HeaderByte6 = 0,
		DatabaseWorkRamSize = 0,
		DatabaseSaveRamSize = 0,
		Prg = Prg,
		Chr = Chr,
		Trainer = nil,
		PrgChrCrc32 = Crc32(Full, 0, buffer.len(Full)),
		PrgCrc32 = Crc32(Prg, 0, buffer.len(Prg)),
	}

	if const Entry = FindGame(Info.PrgChrCrc32) then
		ApplyDatabase(Info, Entry)
	end

	if Info.MapperId == UnifBoards.Boards.UnknownBoard then
		error(`unsupported UNIF board {MapperName}`)
	end
	return Info
end

-- MesenCE's FdsLoader::LoadRom
const function LoadFds(File: buffer, FileName: string): RomInfo
	const Empty = buffer.create(0)
	return {
		MapperId = 65535,
		SubMapperId = 0,
		Mirroring = 1,
		HasBattery = false,
		HasTrainer = false,
		HasEpsm = false,
		System = "FDS",
		VsType = 0,
		VsPpuModel = 1,
		InputType = 0,
		BusConflicts = 0,
		IsNes20 = false,
		IsInDatabase = false,
		Board = "",
		Chip = "",
		ChrRamSize = -1,
		SaveChrRamSize = -1,
		WorkRamSize = -1,
		SaveRamSize = -1,
		HeaderWorkRamSize = -1,
		HeaderSaveRamSize = -1,
		HeaderByte6 = 0,
		DatabaseWorkRamSize = 0,
		DatabaseSaveRamSize = 0,
		Prg = Empty,
		Chr = Empty,
		Trainer = nil,
		PrgChrCrc32 = 0,
		PrgCrc32 = Crc32(File, 0, buffer.len(File)),
		Disk = FdsDisk.Load(File, string.sub(string.lower(FileName), -3) == ".qd"),
	}
end

const function LoadNsf(File: buffer): RomInfo
	const Header, Prg = LoadNsfFile(File)
	return {
		MapperId = 65534,
		SubMapperId = 0,
		Mirroring = 0,
		HasBattery = false,
		HasTrainer = false,
		HasEpsm = false,
		-- Flags 1: PAL only
		System = if Header.Flags == 0x01 then "NesPal" else "Unknown",
		VsType = 0,
		VsPpuModel = 1,
		InputType = 0,
		BusConflicts = 0,
		IsNes20 = false,
		IsInDatabase = false,
		Board = "",
		Chip = "",
		ChrRamSize = -1,
		SaveChrRamSize = -1,
		WorkRamSize = -1,
		SaveRamSize = -1,
		HeaderWorkRamSize = -1,
		HeaderSaveRamSize = -1,
		HeaderByte6 = 0,
		DatabaseWorkRamSize = 0,
		DatabaseSaveRamSize = 0,
		Prg = Prg,
		Chr = buffer.create(0),
		Trainer = nil,
		PrgChrCrc32 = Crc32(Prg, 0, buffer.len(Prg)),
		PrgCrc32 = Crc32(Prg, 0, buffer.len(Prg)),
		Nsf = Header,
	}
end

-- MesenCE's StudyBoxLoader::LoadRom (the PRG ROM is the StudyBox BIOS, supplied by the console)
const function LoadStudyBox(File: buffer): RomInfo
	const Empty = buffer.create(0)
	return {
		MapperId = 65533,
		SubMapperId = 0,
		Mirroring = 0,
		HasBattery = false,
		HasTrainer = false,
		HasEpsm = false,
		System = "Famicom",
		VsType = 0,
		VsPpuModel = 1,
		InputType = 0,
		BusConflicts = 0,
		IsNes20 = false,
		IsInDatabase = false,
		Board = "",
		Chip = "",
		ChrRamSize = -1,
		SaveChrRamSize = -1,
		WorkRamSize = -1,
		SaveRamSize = -1,
		HeaderWorkRamSize = -1,
		HeaderSaveRamSize = -1,
		HeaderByte6 = 0,
		DatabaseWorkRamSize = 0,
		DatabaseSaveRamSize = 0,
		Prg = Empty,
		Chr = Empty,
		Trainer = nil,
		PrgChrCrc32 = 0,
		PrgCrc32 = Crc32(File, 0, buffer.len(File)),
		StudyBox = LoadStudyBoxTape(File),
	}
end

-- Loads a ROM file; FileName (optional) feeds MesenCE's region-from-name fallback and the QD disk format
const function LoadRom(File: buffer, FileName: string?): RomInfo
	if buffer.len(File) < 15 then
		error("invalid ROM file: too small")
	end

	local Info: RomInfo
	if buffer.readstring(File, 0, 4) == "NES\x1A" then
		Info = LoadINes(File)
	elseif buffer.readstring(File, 0, 4) == "UNIF" then
		Info = LoadUnif(File)
	elseif buffer.readstring(File, 0, 4) == "FDS\x1A" or buffer.readstring(File, 0, 15) == "\x01*NINTENDO-HVC*" then
		Info = LoadFds(File, FileName or "")
	elseif buffer.readstring(File, 0, 5) == "NESM\x1A" or buffer.readstring(File, 0, 4) == "NSFE" then
		Info = LoadNsf(File)
	elseif buffer.readstring(File, 0, 4) == "STBX" then
		Info = LoadStudyBox(File)
	else
		error("unsupported ROM format")
	end

	if Info.System == "Unknown" then
		Info.System = GetSystemFromFileName(FileName or "")
	end

	return Info
end

return LoadRom
