--!optimize 2

--[[
	Builds test movie scripts into binary movies under Tests/out/movies.
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const Paths = require("./Paths")

-- Builds Tests/Movies/<Script> and returns the binary movie path
const function BuildMovie(Script: string): string
	if not Fs.exists(Paths.Output) then
		Fs.mkdir(Paths.Output)
	end

	if not Fs.exists(Paths.BuiltMovies) then
		Fs.mkdir(Paths.BuiltMovies)
	end

	const OutputPath = `{Paths.BuiltMovies}/{string.gsub(Script, "%.txt$", "")}.nesm`
	const Result = Process.run({ "lute", "run", "Tools/MakeMovie.luau", `{Paths.MovieScripts}/{Script}`, OutputPath })

	if Result.exitcode ~= 0 then
		error(`movie build failed for {Script}: {Result.stderr}`)
	end

	return OutputPath
end

return BuildMovie
