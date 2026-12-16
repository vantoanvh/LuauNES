--!optimize 2

--[[
	NSF and NSFe music files, a port of MesenCE's NsfLoader and NsfeLoader: the header fields playback uses
	and the PRG image (the data placed at its load address within 4 KB banks, padded to whole banks).
	Metadata (titles, track times) is not kept.
]]

export type Nsf = {
	TotalSongs: number,
	StartingSong: number,
	LoadAddress: number,
	InitAddress: number,
	PlayAddress: number,
	PlaySpeedNtsc: number,
	PlaySpeedPal: number,
	-- The 8 bank values for $5FF8-$5FFF, 1-based
	BankSetup: { number },
	-- 0: NTSC, 1: PAL, 2: both
	Flags: number,
	SoundChips: number,
}

-- The PRG image: LoadAddress % 4 KB zero bytes, then the data, padded to a multiple of 4 KB
const function BuildPrg(File: buffer, Offset: number, Length: number, LoadAddress: number): buffer
	const Lead = LoadAddress % 0x1000
	const Size = (Lead + Length + 0xFFF) // 0x1000 * 0x1000
	const Prg = buffer.create(Size)
	buffer.copy(Prg, Lead, File, Offset, Length)
	return Prg
end

-- MesenCE's NsfLoader::InitializeFromHeader checks and defaults
const function Finish(Header: Nsf)
	if Header.LoadAddress < 0x6000 or Header.TotalSongs == 0 then
		error("invalid NSF file")
	end
	if Header.PlaySpeedNtsc == 0 then
		Header.PlaySpeedNtsc = 16639
	end
	if Header.PlaySpeedPal == 0 then
		Header.PlaySpeedPal = 19997
	end
	if Header.StartingSong > Header.TotalSongs or Header.StartingSong == 0 then
		Header.StartingSong = 1
	end
end

const function LoadNsf(File: buffer): (Nsf, buffer)
	if buffer.len(File) < 0x80 then
		error("invalid NSF file: too small")
	end

	const BankSetup = table.create(8, 0)
	for Index = 1, 8 do
		BankSetup[Index] = buffer.readu8(File, 0x70 + Index - 1)
	end

	local PlaySpeedNtsc = buffer.readu16(File, 0x6E)
	if PlaySpeedNtsc == 16666 or PlaySpeedNtsc == 16667 then
		PlaySpeedNtsc = 16639
	end
	local PlaySpeedPal = buffer.readu16(File, 0x78)
	if PlaySpeedPal == 20000 then
		PlaySpeedPal = 19997
	end

	const Header = {
		TotalSongs = buffer.readu8(File, 0x06),
		StartingSong = buffer.readu8(File, 0x07),
		LoadAddress = buffer.readu16(File, 0x08),
		InitAddress = buffer.readu16(File, 0x0A),
		PlayAddress = buffer.readu16(File, 0x0C),
		PlaySpeedNtsc = PlaySpeedNtsc,
		PlaySpeedPal = PlaySpeedPal,
		BankSetup = BankSetup,
		Flags = buffer.readu8(File, 0x7A),
		SoundChips = buffer.readu8(File, 0x7B),
	}

	const Prg = BuildPrg(File, 0x80, buffer.len(File) - 0x80, Header.LoadAddress)
	Finish(Header)
	return Header, Prg
end

const function LoadNsfe(File: buffer): (Nsf, buffer)
	const Header = {
		TotalSongs = 0,
		StartingSong = 0,
		LoadAddress = 0,
		InitAddress = 0,
		PlayAddress = 0,
		PlaySpeedNtsc = 0,
		PlaySpeedPal = 0,
		BankSetup = table.create(8, 0),
		Flags = 0,
		SoundChips = 0,
	}
	local Prg = buffer.create(0)
	local Ended = false
	local Position = 4
	const Size = buffer.len(File)

	while Position + 4 <= Size do
		const Length = buffer.readu32(File, Position)
		const Data = Position + 8
		const ChunkEnd = Data + Length
		if ChunkEnd > Size then
			break
		end

		const FourCC = buffer.readstring(File, Position + 4, 4)
		if FourCC == "INFO" then
			Header.LoadAddress = buffer.readu16(File, Data)
			Header.InitAddress = buffer.readu16(File, Data + 2)
			Header.PlayAddress = buffer.readu16(File, Data + 4)
			Header.Flags = buffer.readu8(File, Data + 6)
			Header.SoundChips = buffer.readu8(File, Data + 7)
			Header.TotalSongs = buffer.readu8(File, Data + 8)
			-- NSFe's starting song is 0-based
			Header.StartingSong = (buffer.readu8(File, Data + 9) + 1) % 0x100
			Header.PlaySpeedNtsc = 16639
			Header.PlaySpeedPal = 19997
		elseif FourCC == "DATA" then
			Prg = BuildPrg(File, Data, Length, Header.LoadAddress)
		elseif FourCC == "NEND" then
			Ended = true
			break
		elseif FourCC == "BANK" then
			for Index = 1, 8 do
				Header.BankSetup[Index] = if Index <= Length then buffer.readu8(File, Data + Index - 1) else 0
			end
		elseif string.byte(FourCC, 1) >= 65 and string.byte(FourCC, 1) <= 90 then
			-- An unknown required chunk (upper-case first letter) cannot be skipped
			break
		end

		Position = ChunkEnd
	end

	if not Ended then
		error("invalid NSFe file")
	end
	Finish(Header)
	return Header, Prg
end

-- Loads an NSF ("NESM\x1A") or NSFe ("NSFE") file
const function Load(File: buffer): (Nsf, buffer)
	if buffer.readstring(File, 0, 4) == "NSFE" then
		return LoadNsfe(File)
	end
	return LoadNsf(File)
end

return Load
