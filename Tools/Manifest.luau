--!optimize 2

--[[
	Reads and writes per-frame hash manifests (format written by the oracle host):
	"# key value" header lines, then "<video-sha1> <level-sha1> <pcm-sha1>" per frame, in frame order, followed by
	" key=<sha1>" columns: epsm (ROMs with an EPSM), subvideo, sublevel and subpcm (VS DualSystem sub console).
]]

export type Frame = {
	Video: string,
	Level: string,
	Pcm: string,
	-- Only for ROMs with an EPSM
	Epsm: string?,
	-- Only for VS DualSystem games
	SubVideo: string?,
	SubLevel: string?,
	SubPcm: string?,
}

export type Manifest = {
	Header: { [string]: string },
	Frames: { Frame },
}

const function Parse(Text: string): Manifest
	const Header: { [string]: string } = {}
	const Frames: { Frame } = {}

	for Line in string.gmatch(Text, "[^\r\n]+") do
		const Key, Value = string.match(Line, "^# (%S+) (.*)$")

		if Key then
			Header[Key] = Value

			continue
		end

		const Video, Level, Pcm, Extra = string.match(Line, "^(%x+) (%x+) (%x+)(.*)$")

		if Video == nil then
			error(`bad manifest line '{Line}'`)
		end

		const Columns: { [string]: string } = {}

		for Name, Hash in string.gmatch(Extra :: string, " (%l+)=(%x+)") do
			Columns[Name] = Hash
		end

		table.insert(Frames, {
			Video = Video :: string,
			Level = Level :: string,
			Pcm = Pcm :: string,
			Epsm = Columns.epsm,
			SubVideo = Columns.subvideo,
			SubLevel = Columns.sublevel,
			SubPcm = Columns.subpcm,
		})
	end

	return { Header = Header, Frames = Frames }
end

const function Format(Parsed: Manifest): string
	const Lines: { string } = {}

	for _, Key in { "rom", "movie", "frames" } do
		if const Value = Parsed.Header[Key] then
			table.insert(Lines, `# {Key} {Value}`)
		end
	end

	for _, Frame in Parsed.Frames do
		local Line = `{Frame.Video} {Frame.Level} {Frame.Pcm}`

		if Frame.Epsm then
			Line ..= ` epsm={Frame.Epsm}`
		end

		if Frame.SubVideo then
			Line ..= ` subvideo={Frame.SubVideo} sublevel={Frame.SubLevel} subpcm={Frame.SubPcm}`
		end

		table.insert(Lines, Line)
	end

	table.insert(Lines, "")

	return table.concat(Lines, "\n")
end

return {
	Parse = Parse,
	Format = Format,
}
