--!optimize 2

--[[
	Public entry point of the NES core.

	Usage
		local Console = Nes.New(RomBuffer, { FileName = "Game (E).nes" })
		Console.RunFrame()
		local Frame = Console.GetScreenBuffer()
]]

const NewConsole = require("@self/Console")

return {
	New = NewConsole,
}
