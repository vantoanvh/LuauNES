--!optimize 2

--[[
	Runs the Luau core on every test case (or those whose name contains the filter argument) and compares
	per-frame video, audio-level and PCM hashes with Tests/Manifests. Reports the first mismatching frame
	of each stream per case.

	Usage: lute run Tools/Verify.luau [name-filter] [--video-only] [--check-rgba] [--save-state <frame>] [--shard <index>/<count>]

	--check-rgba also runs the console in RGBA screen mode and checks every frame equals the index frame
	mapped through the palette (the release pixel path against the verified one).
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const Cases = require("@Tests/Cases")
const Manifest = require("./Manifest")
const BuildMovie = require("./Movies")
const Paths = require("./Paths")
const RunCase = require("./RunCase")

const function ReadFile(Path: string): string
	const Handle = Fs.open(Path, "r")
	const Contents = Fs.read(Handle)
	Fs.close(Handle)
	return Contents
end

const Arguments = Process.args
local Filter: string? = nil
local VideoOnly = false
local CheckRgba = false
local SaveStateAt: number? = nil
local ShardIndex = 1
local ShardCount = 1
local ArgumentIndex = 2
while ArgumentIndex <= #Arguments do
	const Argument = Arguments[ArgumentIndex]
	if Argument == "--video-only" then
		VideoOnly = true
	elseif Argument == "--check-rgba" then
		CheckRgba = true
	elseif Argument == "--save-state" then
		ArgumentIndex += 1
		SaveStateAt = tonumber(Arguments[ArgumentIndex]) or error("--save-state expects a frame number")
	elseif Argument == "--shard" then
		ArgumentIndex += 1
		const Index, Count = string.match(Arguments[ArgumentIndex], "^(%d+)/(%d+)$")
		ShardIndex = tonumber(Index) or error("--shard expects <index>/<count>")
		ShardCount = tonumber(Count) :: number
	else
		Filter = Argument
	end
	ArgumentIndex += 1
end

local Passed = 0
local Failed = 0
local Selected = 0

for _, Case in Cases do
	if Filter and not string.find(Case.Name, Filter, 1, true) then
		continue
	end
	Selected += 1
	if (Selected - 1) % ShardCount + 1 ~= ShardIndex then
		continue
	end

	const Expected = Manifest.Parse(ReadFile(`{Paths.Manifests}/{Case.Name}.txt`))
	const Rom = buffer.fromstring(ReadFile(Case.Rom))
	const StartTime = os.clock()
	const Ran, Result = pcall(RunCase, Rom, Expected, {
		FileName = string.match(Case.Rom, "[^/]+$"),
		Region = if Case.Region then `{string.upper(string.sub(Case.Region, 1, 1))}{string.sub(Case.Region, 2)}` else nil,
		Movie = if Case.Movie then buffer.fromstring(ReadFile(BuildMovie(Case.Movie))) else nil,
		FdsBios = if Case.FdsBios then buffer.fromstring(ReadFile(Case.FdsBios)) else nil,
		Frames = Case.Frames,
		VideoOnly = VideoOnly,
		CheckRgba = CheckRgba,
		SaveStateAt = SaveStateAt,
	})
	if not Ran then
		Failed += 1
		print(`ERROR {Case.Name}: {Result}`)
		continue
	end

	const Mismatches = Result :: { string }
	const Speed = string.format("%.1f fps", Case.Frames / (os.clock() - StartTime))
	if #Mismatches == 0 then
		Passed += 1
		print(`PASS {Case.Name} ({Speed})`)
	else
		Failed += 1
		print(`FAIL {Case.Name}: {table.concat(Mismatches, " ")} ({Speed})`)
	end
end

print(`{Passed} passed, {Failed} failed`)
if Failed > 0 then
	Process.exit(1)
end
