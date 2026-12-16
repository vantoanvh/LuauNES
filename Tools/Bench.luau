--!optimize 2

--[[
	Measures emulation speed in the interpreter (as on most Roblox clients): copies Source/Core to
	Tests/out/bench/Core with every --!native line removed, then runs each benchmark ROM in a fresh
	lute process (best of 3 runs) and prints frames per second and the multiple of real time.

	Machine speed varies between runs (frequency scaling), so each run also times a fixed calibration
	workload next to the emulation; "normalized" scales the result to a calibration time of 1 second,
	which is the figure to compare between code changes.

	Usage: lute run Tools/Bench.luau [--native]
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const BenchRoot = "Tests/out/bench"
const CoreSource = "Source/Core"

const Benchmarks = {
	{ Name = "AccuracyCoin", Rom = "Roms/AccuracyCoin.nes", Frames = 600, FrameRate = 60.0988 },
	{ Name = "SpriteCans", Rom = "Roms/TestRoms/spritecans-2011/spritecans.nes", Frames = 600, FrameRate = 60.0988 },
	{ Name = "Stars", Rom = "Roms/TestRoms/stars_se/StarsSE.NES", Frames = 600, FrameRate = 60.0988 },
	{ Name = "Kirby", Rom = "Roms/KirbyAdventure.nes", Frames = 600, FrameRate = 60.0988 },
	{ Name = "SMB3", Rom = "Roms/SMB3.nes", Frames = 600, FrameRate = 60.0988 },
	{ Name = "LaserInvasion", Rom = "Roms/LaserInvasion.nes", Frames = 600, FrameRate = 60.0988 },
}

const RunnerSource = [[
const Fs = require("@lute/fs")
const Process = require("@lute/process")
const Nes = require("./Core")

-- Fixed workload mixing calls, upvalues, tables, bit32 and buffer access
local function Calibrate(): number
	const Data = buffer.create(256)
	const Table = table.create(256, 0)
	local Accumulator = 0
	local function Step(Value: number): number
		return bit32.band(Value * 3 + Accumulator, 0xFF)
	end
	const Start = os.clock()
	for Index = 1, 4000000 do
		const Value = Step(Index)
		buffer.writeu8(Data, Value, bit32.bxor(buffer.readu8(Data, Value), Index))
		Table[Value + 1] += 1
		Accumulator = bit32.band(Accumulator + Table[Value + 1], 0xFFFF)
	end
	return os.clock() - Start
end

const Handle = Fs.open(Process.args[2], "r")
const Rom = buffer.fromstring(Fs.read(Handle))
Fs.close(Handle)

const Frames = tonumber(Process.args[3]) :: number
const Console = Nes.New(Rom, {})
const CalibrationBefore = Calibrate()
const Start = os.clock()
for _ = 1, Frames do
	Console.RunFrame()
	Console.GetScreenBuffer()
	Console.TakeAudioLog()
end
const Elapsed = os.clock() - Start
const Calibration = (CalibrationBefore + Calibrate()) / 2
print(`{Frames / Elapsed} {Frames / Elapsed * Calibration}`)
]]

const function CopyTree(Source: string, Destination: string, StripNative: boolean)
	if not Fs.exists(Destination) then
		Fs.mkdir(Destination)
	end
	for _, Entry in Fs.listdir(Source) do
		const SourcePath = `{Source}/{Entry.name}`
		const DestinationPath = `{Destination}/{Entry.name}`
		if Entry.type == "dir" then
			CopyTree(SourcePath, DestinationPath, StripNative)
		else
			const Handle = Fs.open(SourcePath, "r")
			local Contents = Fs.read(Handle)
			Fs.close(Handle)
			if StripNative then
				Contents = string.gsub(Contents, "%-%-!native\r?\n", "")
			end
			const Output = Fs.open(DestinationPath, "w")
			Fs.write(Output, Contents)
			Fs.close(Output)
		end
	end
end

const Native = Process.args[2] == "--native"

if not Fs.exists("Tests/out") then
	Fs.mkdir("Tests/out")
end
if not Fs.exists(BenchRoot) then
	Fs.mkdir(BenchRoot)
end
CopyTree(CoreSource, `{BenchRoot}/Core`, not Native)

const RunnerHandle = Fs.open(`{BenchRoot}/Run.luau`, "w")
Fs.write(RunnerHandle, RunnerSource)
Fs.close(RunnerHandle)

print(if Native then "Native codegen" else "Interpreter")
for _, Benchmark in Benchmarks do
	local FramesPerSecond = 0
	local Normalized = 0
	for _ = 1, 3 do
		const Result = Process.run({ "lute", "run", `{BenchRoot}/Run.luau`, Benchmark.Rom, tostring(Benchmark.Frames) })
		if Result.exitcode ~= 0 then
			error(`{Benchmark.Name}: {Result.stderr}`)
		end
		const Raw, Scaled = string.match(Result.stdout, "^(%S+) (%S+)")
		FramesPerSecond = math.max(FramesPerSecond, tonumber(Raw) :: number)
		Normalized = math.max(Normalized, tonumber(Scaled) :: number)
	end
	print(string.format("%-14s %7.1f fps  %5.2fx real time  normalized %6.1f", Benchmark.Name, FramesPerSecond, FramesPerSecond / Benchmark.FrameRate, Normalized))
end
