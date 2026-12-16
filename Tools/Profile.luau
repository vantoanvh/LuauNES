--!optimize 2

--[[
	Profiles the interpreted benchmark copy (run Tools/Bench.luau first) on one ROM and prints the
	functions with the most self time.

	Usage: lute run Tools/Profile.luau <rom> [frames]
]]

const Process = require("@lute/process")

const Rom = Process.args[2] or error("usage: lute run Tools/Profile.luau <rom> [frames]")
const Frames = Process.args[3] or "300"

const Result = Process.run({ "lute", "run", "--profile", "--profile-output", "Tests/out/bench/profile.json", "Tests/out/bench/Run.luau", Rom, Frames })
if Result.exitcode ~= 0 then
	error(Result.stderr)
end

const Summary = Process.run({ "node", "Tools/ProfileSummary.mjs", "Tests/out/bench/profile.json" })
print(Summary.stdout)
