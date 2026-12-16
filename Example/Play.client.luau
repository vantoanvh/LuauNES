--!optimize 2

--[[
	Plays the baked ROM (Tools/BakeRom.luau) full screen with sound, on controller 1 or with a Zapper in port 2.

	Attributes
		WaveformAsset  string   the uploaded Build/NesWaveforms.wav, for sound in a published game
		LoopsOnly      boolean  plays that file in Studio too, instead of the exact sound
		Parallel       boolean  false runs the frames on the main thread; by default they run in a parallel phase
]]

const Players = game:GetService("Players")
const SoundService = game:GetService("SoundService")

const Nes = require("@Nes/Core")
const NewAudio = require("@Nes/Roblox/Audio")
const NewPlayer = require("@Nes/Roblox/Player")
const NewScreen = require("@Nes/Roblox/Screen")
const NewControls = require("./Controls")
const NewZapperAim = require("./ZapperAim")
const Rom = require("./Rom")

-- "Zapper" in port 2 for light gun games
const Ports = { "Controller", "Controller" }

const function NewPicture(Gui: ScreenGui, Image: Content): ImageLabel
	const Picture = Instance.new("ImageLabel")
	Picture.Name = "Picture"
	Picture.BackgroundTransparency = 1
	Picture.AnchorPoint = Vector2.new(0.5, 0.5)
	Picture.Position = UDim2.fromScale(0.5, 0.5)
	Picture.Size = UDim2.fromScale(1, 1)
	Picture.ResampleMode = Enum.ResamplerMode.Pixelated
	Picture.ImageContent = Image

	const Aspect = Instance.new("UIAspectRatioConstraint")
	Aspect.AspectRatio = 256 / 240
	Aspect.Parent = Picture
	Picture.Parent = Gui

	return Picture
end

const PlayerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
const Gui = Instance.new("ScreenGui")
Gui.Name = "Nes"
Gui.ResetOnSpawn = false
Gui.ScreenInsets = Enum.ScreenInsets.None

const Background = Instance.new("Frame")
Background.Name = "Background"
Background.BackgroundColor3 = Color3.new(0, 0, 0)
Background.Size = UDim2.fromScale(1, 1)
Background.ZIndex = 0
Background.Parent = Gui
Gui.Parent = PlayerGui

const Console = Nes.New(Rom.Data, { FileName = Rom.FileName, Ports = Ports })
const Screen = NewScreen()
const Picture = NewPicture(Gui, Screen.Content)

NewControls(PlayerGui, function(Mask: number, Pressed: boolean)
	Console.SetButton(0, Mask, Pressed)
end)

if Ports[2] == "Zapper" then
	NewZapperAim(Picture, function(X: number?, Y: number?, Trigger: boolean)
		Console.SetZapper(1, X, Y, Trigger)
	end)
end

const WaveformAsset = script:GetAttribute("WaveformAsset") :: string?
const LoopsOnly = script:GetAttribute("LoopsOnly") :: boolean?
const Parallel = script:GetAttribute("Parallel") ~= false
NewPlayer(Console, Screen, NewAudio(Console, SoundService, WaveformAsset, LoopsOnly), { Parallel = Parallel }).Start()
