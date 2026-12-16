--!optimize 2

--[[
	StudyBox tape images (.studybox), a port of MesenCE's StudyBoxLoader and the header checks of its
	WavReader: "STBX" with a version 0x100 chunk, PAGE chunks (lead-in and data start positions in audio
	samples, then the page bytes) in tape order, and an optional AUDI chunk holding the tape's audio as a WAV
	file. Invalid images raise an error (MesenCE fails the load).

	The audio is only used when it is a mono 16-bit WAV; its sample rate also times the tape's lead-ins
	(44100 Hz without usable audio).
]]

export type Page = {
	LeadInOffset: number,
	AudioOffset: number,
	Data: buffer,
}

export type Audio = {
	File: buffer,
	SampleRate: number,
	-- Position of the first sample in File
	DataStart: number,
}

export type Tape = {
	Pages: { Page },
	-- Usable tape audio (MesenCE's WavReader), if any
	Audio: Audio?,
	SampleRate: number,
}

const DefaultSampleRate = 44100

-- MesenCE's WavReader::Create: a mono 16-bit RIFF WAVE file whose header sizes are consistent
const function ReadWav(File: buffer): Audio?
	const Length = buffer.len(File)
	if Length < 100 or buffer.readstring(File, 0, 4) ~= "RIFF" or buffer.readstring(File, 8, 4) ~= "WAVE" or buffer.readstring(File, 12, 4) ~= "fmt " then
		return nil
	end
	if buffer.readu32(File, 4) + 8 ~= Length then
		return nil
	end
	const FmtSize = buffer.readu32(File, 16)
	if FmtSize > 50 or buffer.readstring(File, 20 + FmtSize, 4) ~= "data" then
		return nil
	end
	const HeaderSize = 28 + FmtSize
	const DataSize = buffer.readu32(File, 24 + FmtSize)
	if buffer.readu16(File, 22) ~= 1 or buffer.readu16(File, 34) ~= 16 or DataSize + HeaderSize > Length then
		return nil
	end
	return { File = File, SampleRate = buffer.readu32(File, 24), DataStart = HeaderSize }
end

const function LoadStudyBoxTape(File: buffer): Tape
	const Length = buffer.len(File)
	if Length < 16 then
		error("invalid StudyBox tape: file is too small")
	end
	if buffer.readstring(File, 0, 4) ~= "STBX" then
		error("invalid StudyBox tape")
	end
	if buffer.readu32(File, 4) ~= 4 then
		error("invalid StudyBox tape: unexpected header length")
	end
	const Version = buffer.readu32(File, 8)
	if Version ~= 0x100 then
		error(`unsupported StudyBox tape version {Version}`)
	end

	const Pages: { Page } = {}
	local AudioFile: buffer? = nil
	local Position = 12
	local PreviousAudioOffset = 0
	local PreviousLeadInOffset = 0

	const function ReadInt(): number
		if Position + 4 > Length then
			error("invalid StudyBox tape: truncated chunk")
		end
		const Value = buffer.readu32(File, Position)
		Position += 4
		return Value
	end

	while Position < Length - 4 do
		const Tag = buffer.readstring(File, Position, 4)
		Position += 4
		if Tag == "PAGE" then
			const PageSize = ReadInt()
			const LeadInOffset = ReadInt()
			const AudioOffset = ReadInt()
			if AudioOffset < LeadInOffset then
				error("invalid StudyBox tape: a page's lead-in must start before its data")
			end
			if AudioOffset < PreviousAudioOffset or LeadInOffset < PreviousLeadInOffset then
				error("invalid StudyBox tape: PAGE chunks must be in tape order")
			end
			PreviousAudioOffset = AudioOffset
			PreviousLeadInOffset = LeadInOffset
			if PageSize < 8 or Length - Position < PageSize - 8 then
				error("invalid StudyBox tape: bad PAGE size")
			end
			const Data = buffer.create(PageSize - 8)
			buffer.copy(Data, 0, File, Position, PageSize - 8)
			Position += PageSize - 8
			table.insert(Pages, { LeadInOffset = LeadInOffset, AudioOffset = AudioOffset, Data = Data })
		elseif Tag == "AUDI" then
			const AudioSize = ReadInt()
			const FileType = ReadInt()
			if FileType ~= 0 then
				error(`unsupported StudyBox audio type {FileType}`)
			end
			if AudioSize < 4 or Length - Position < AudioSize - 4 then
				error("invalid StudyBox tape: bad AUDI size")
			end
			const Audio = buffer.create(AudioSize - 4)
			buffer.copy(Audio, 0, File, Position, AudioSize - 4)
			AudioFile = Audio
			-- The audio is the last chunk
			break
		else
			error("invalid StudyBox tape: unsupported chunk")
		end
	end

	if #Pages == 0 then
		error("invalid StudyBox tape: no pages")
	end

	const Audio = if AudioFile then ReadWav(AudioFile) else nil
	return {
		Pages = Pages,
		Audio = Audio,
		SampleRate = if Audio then Audio.SampleRate else DefaultSampleRate,
	}
end

return LoadStudyBoxTape
