--!optimize 2

--[[
	Runs a console at its exact speed on the client: emulates the frames that are due before each display
	frame, shows the newest one and plays their sound. Optional: a script can call Console.RunFrame itself.

	Usage
		local Player = NewPlayer(Console, NewScreen(), NewAudio(Console, SoundService))
		Player.Start()

	Design Notes
		Emulation time is counted in console frames. One frame runs per display frame while the time owed
		stays between SkipBelow and RunExtraFrom, so a display close to the console's rate shows every frame
		once instead of alternating between none and two.
		A client that cannot keep up runs at most MaxFramesPerStep frames per display frame and slows down.
]]

const RunService = game:GetService("RunService")

const Nes = require("@Core/Console")
const NewAudio = require("./Audio")
const NewScreen = require("./Screen")

-- CPU cycles per frame: 341 dots on 262 lines with every other frame a dot shorter at 3 dots per cycle (NTSC), on
-- 312 lines at 3.2 (PAL) or 3 (Dendy), over the clock rates
const FrameRates = {
	Ntsc = 1789773 * 3 / (341 * 262 - 0.5),
	Pal = 1662607 * 3.2 / (341 * 312),
	Dendy = 1773448 * 3 / (341 * 312),
}
const SkipBelow = 0.25
const RunExtraFrom = 1.75
const MaxFramesPerStep = 4

export type Player = {
	Start: () -> (),
	Stop: () -> (),
	-- Runs the frames due after DeltaTime seconds; Start calls it before every display frame
	Step: (DeltaTime: number) -> (),
}

-- Without Audio the sound is dropped; without Screen nothing is shown
const function NewPlayer(Console: Nes.Console, Screen: NewScreen.Screen?, Audio: NewAudio.Audio?): Player
	const FrameRate = FrameRates[Console.Region]
	local Connection: RBXScriptConnection? = nil
	local FramesOwed = 0

	const function Step(DeltaTime: number)
		const Speed = if Audio then Audio.GetSpeed() else 1
		FramesOwed += DeltaTime * FrameRate * Speed

		if FramesOwed < SkipBelow then
			return
		end

		local FrameCount = 1

		if FramesOwed >= RunExtraFrom then
			FrameCount = math.min((FramesOwed - RunExtraFrom) // 1 + 2, MaxFramesPerStep)
		end

		for Frame = 1, FrameCount do
			Console.RunFrame(Screen ~= nil and Frame == FrameCount)

			if Audio then
				Audio.Play()
			else
				Console.DropAudio()
			end

			if const Sub = Console.Sub then
				Sub.TakeAudioLog()
			end
		end

		FramesOwed -= FrameCount

		-- Time that could not be made up is dropped
		if FramesOwed >= RunExtraFrom then
			FramesOwed = 0
		end

		if Screen then
			Screen.Write(Console.GetScreenBuffer())
		end
	end

	const function Start()
		if not Connection then
			Connection = RunService.PreRender:Connect(Step)
		end
	end

	const function Stop()
		if Connection then
			Connection:Disconnect()
			Connection = nil
			FramesOwed = 0
		end
	end

	return {
		Start = Start,
		Stop = Stop,
		Step = Step,
	}
end

return NewPlayer
