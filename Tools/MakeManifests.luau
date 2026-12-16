--!optimize 2

--[[
	Runs the MesenCE oracle for every test case (or those whose name contains the filter argument)
	and writes Tests/Manifests/<Name>.txt.

	Usage: lute run Tools/MakeManifests.luau [name-filter]
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const Cases = require("@Tests/Cases")
const BuildMovie = require("./Movies")
const Paths = require("./Paths")

const Filter = Process.args[2]

if not Fs.exists(Paths.Manifests) then
	Fs.mkdir(Paths.Manifests)
end

for _, Case in Cases do
	if Filter and not string.find(Case.Name, Filter, 1, true) then
		continue
	end

	const Arguments = { Paths.Oracle, Case.Rom, `{Paths.Manifests}/{Case.Name}.txt`, "--frames", tostring(Case.Frames) }
	if const MovieScript = Case.Movie then
		table.insert(Arguments, "--movie")
		table.insert(Arguments, BuildMovie(MovieScript))
	end
	if const Region = Case.Region then
		table.insert(Arguments, "--region")
		table.insert(Arguments, Region)
	end
	if const FdsBios = Case.FdsBios then
		table.insert(Arguments, "--fds-bios")
		table.insert(Arguments, FdsBios)
	end

	const Result = Process.run(Arguments)
	if Result.exitcode ~= 0 then
		error(`oracle failed for {Case.Name}: {Result.stderr}`)
	end
	print(`{Case.Name}: {Case.Frames} frames`)
end
