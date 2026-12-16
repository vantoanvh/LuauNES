--!optimize 2

--[[
	Runs a console at its exact speed on the client: emulates the frames that are due before each display
	frame, shows the newest one and plays their sound. Optional: a script can call Console.RunFrame itself.

	Usage
		local Player = NewPlayer(Console, NewScreen(), NewAudio(Console, SoundService))
		Player.Start()

		-- Parallel Luau is on by default (see below); { Parallel = false } runs the frames on the main thread
		local Player = NewPlayer(Console, NewScreen(), NewAudio(Console, SoundService), { Parallel = false })

	Design Notes
		Emulation time is counted in console frames. One frame runs per display frame while the time owed
		stays between SkipBelow and RunExtraFrom, so a display close to the console's rate shows every frame
		once instead of alternating between none and two.
		A client that cannot keep up runs at most MaxFramesPerStep frames per display frame and slows down.

	Parallel Luau
		Unless Parallel is false the frames run in a parallel phase (Heartbeat:ConnectParallel), so the emulation
		leaves the main thread's script time to the rest of the game, and to other Actors on other cores. One
		console is still one thread: this moves the work, it does not split it. The script that creates the
		console, the player and the controls should be a descendant of an Actor, because a console and everything
		it owns belong to one Actor's Luau VM (outside an Actor Roblox just runs the callback in the serial phase); the controls, in that same script, may call Console.SetButton at any
		time (a script never runs in two phases at once).
		A parallel phase may not touch instances, so it only runs the frames and mixes their sound (Audio.Capture).
		It then switches to the serial phase (task.synchronize) to write the screen and the sound (Audio.Present).
		The speed that Audio reports is read there too and used by the next frames.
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

export type Options = {
	-- Run the frames in a parallel phase (default true); see Parallel Luau above
	Parallel: boolean?,
}

export type Player = {
	Start: () -> (),
	Stop: () -> (),
	-- Runs the frames due after DeltaTime seconds; Start calls it before every display frame
	Step: (DeltaTime: number) -> (),
}

-- Without Audio the sound is dropped; without Screen nothing is shown
const function NewPlayer(Console: Nes.Console, Screen: NewScreen.Screen?, Audio: NewAudio.Audio?, Options: Options?): Player
	const FrameRate = FrameRates[Console.Region]
	const Parallel = Options == nil or Options.Parallel ~= false
	local Connection: RBXScriptConnection? = nil
	local FramesOwed = 0
	-- How fast the console runs compared to real time, as Audio last reported it (a parallel phase cannot ask)
	local ParallelSpeed = 1

	-- Runs the frames due after DeltaTime seconds at Speed, calling AfterFrame after each; whether any ran
	const function RunDue(DeltaTime: number, Speed: number, AfterFrame: () -> ()): boolean
		FramesOwed += DeltaTime * FrameRate * Speed

		if FramesOwed < SkipBelow then
			return false
		end

		local FrameCount = 1

		if FramesOwed >= RunExtraFrom then
			FrameCount = math.min((FramesOwed - RunExtraFrom) // 1 + 2, MaxFramesPerStep)
		end

		for Frame = 1, FrameCount do
			Console.RunFrame(Screen ~= nil and Frame == FrameCount)
			AfterFrame()

			if const Sub = Console.Sub then
				Sub.TakeAudioLog()
			end
		end

		FramesOwed -= FrameCount

		-- Time that could not be made up is dropped
		if FramesOwed >= RunExtraFrom then
			FramesOwed = 0
		end

		return true
	end

	const function PlayFrame()
		if Audio then
			Audio.Play()
		else
			Console.DropAudio()
		end
	end

	const function CaptureFrame()
		if Audio then
			Audio.Capture()
		else
			Console.DropAudio()
		end
	end

	const function Step(DeltaTime: number)
		const Speed = if Audio then Audio.GetSpeed() else 1

		if RunDue(DeltaTime, Speed, PlayFrame) and Screen then
			Screen.Write(Console.GetScreenBuffer())
		end
	end

	-- Step for a parallel phase: the frames and their sound run there, the instances are written after it
	const function ParallelStep(DeltaTime: number)
		if not RunDue(DeltaTime, ParallelSpeed, CaptureFrame) then
			return
		end

		-- Outside an Actor there is nothing to leave
		pcall(task.synchronize)

		if Screen then
			Screen.Write(Console.GetScreenBuffer())
		end

		if Audio then
			Audio.Present()
			ParallelSpeed = Audio.GetSpeed()
		end
	end

	const function Start()
		if not Connection then
			Connection = if Parallel then RunService.Heartbeat:ConnectParallel(ParallelStep) else RunService.PreRender:Connect(Step)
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
