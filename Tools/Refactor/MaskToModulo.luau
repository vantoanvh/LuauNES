--!optimize 2

--[[
	Rewrites bit32.band(X, M) with M = 2^n - 1 (a literal) into X % 2^n. The two agree for every integer X
	(Luau's % is floored, so negative X wraps like a two's complement mask) and % avoids a builtin call
	(about 2 ns against 5 ns in the interpreter).

	Usage: lute run Tools/Refactor/MaskToModulo.luau <file>...
]]

const Process = require("@lute/process")
const Fs = require("@lute/fs")

const Call = "bit32.band("

-- Index just past the ')' closing the '(' at Open, and the top-level comma positions inside
const function ScanArguments(Source: string, Open: number): (number?, { number })
	local Depth = 0
	const Commas: { number } = {}
	local Index = Open

	while Index <= #Source do
		const Char = string.sub(Source, Index, Index)

		if Char == "(" or Char == "{" or Char == "[" then
			Depth += 1
		elseif Char == ")" or Char == "}" or Char == "]" then
			Depth -= 1

			if Depth == 0 then
				return Index + 1, Commas
			end
		elseif Char == "," and Depth == 1 then
			table.insert(Commas, Index)
		elseif Char == '"' or Char == "'" or Char == "`" then
			return nil, Commas
		end

		Index += 1
	end

	return nil, Commas
end

const function Trim(Text: string): string
	return (string.gsub(Text, "^%s*(.-)%s*$", "%1"))
end

-- 2^n for a literal mask 2^n - 1 (n >= 1), else nil
const function ModulusOf(Literal: string): number?
	const Value = tonumber(Literal)

	if Value == nil or Value < 1 or Value ~= Value // 1 then
		return nil
	end

	const Modulus = Value + 1

	if bit32.btest(Modulus, Modulus - 1) or Modulus > 0x100000000 then
		return nil
	end

	return Modulus
end

-- Whether Text needs parentheses as the left operand of %
const function IsSimpleOperand(Text: string): boolean
	return string.match(Text, "^[%w_%.]+$") ~= nil or string.match(Text, "^[%w_%.]+%b()$") ~= nil or string.match(Text, "^[%w_%.]+%b[]$") ~= nil
end

const function Rewrite(Source: string): (string, number)
	local Count = 0
	local Result = Source
	local SearchFrom = 1

	while true do
		const Start = string.find(Result, Call, SearchFrom, true)

		if Start == nil then
			break
		end

		const Open = Start + #Call - 1
		const After, Commas = ScanArguments(Result, Open)

		if After == nil or #Commas ~= 1 then
			SearchFrom = Start + #Call

			continue
		end

		const Operand = Trim(string.sub(Result, Open + 1, Commas[1] - 1))
		const Mask = Trim(string.sub(Result, Commas[1] + 1, After - 2))
		const Modulus = ModulusOf(Mask)

		if Modulus == nil then
			SearchFrom = Start + #Call

			continue
		end

		const Left = if IsSimpleOperand(Operand) then Operand else `({Operand})`
		local Replacement = `{Left} % {string.format("0x%X", Modulus)}`
		-- Unary operators bind tighter than %
		const Before = string.match(string.sub(Result, 1, Start - 1), "(%S)%s*$")

		if Before == "-" or Before == "#" or string.match(string.sub(Result, 1, Start - 1), "not%s*$") then
			Replacement = `({Replacement})`
		end

		Result = `{string.sub(Result, 1, Start - 1)}{Replacement}{string.sub(Result, After)}`
		Count += 1
		-- Rescan from the start: the operand may hold further masks
		SearchFrom = 1
	end

	return Result, Count
end

for Index = 2, #Process.args do
	const Path = Process.args[Index]
	const Handle = Fs.open(Path, "r")
	const Source = Fs.read(Handle)

	Fs.close(Handle)

	const Result, Count = Rewrite(Source)

	if Count > 0 then
		const Output = Fs.open(Path, "w")

		Fs.write(Output, Result)
		Fs.close(Output)
	end

	print(`{Path}: {Count}`)
end
