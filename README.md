# LuauNES

![Version](https://img.shields.io/badge/version-v2.1.0-blue?style=plastic)
[![License](https://img.shields.io/badge/license-GPL--3.0-97ca00?style=plastic)](LICENSE)
[![Release](https://img.shields.io/badge/release-latest-darkblue?style=plastic)](https://github.com/vantoanvh/LuauNES/releases/latest)
[![Devforum](https://img.shields.io/badge/devforum-videos-cyan?style=plastic)](https://devforum.roblox.com/t/fastest-nes-emulator-in-roblox/4524040?u=vantoanvh_dev)

A fast, accurate **NES** emulator for Roblox, written in Luau. Version 2 is a full rewrite: a port of
**[MesenCE](https://github.com/nesdev-org/MesenCE)**, checked against it frame by frame.

- **Accurate:** passes all 147/147 [AccuracyCoin](https://github.com/100thCoin/AccuracyCoin) tests, and matches MesenCE's
  video and audio on every frame of 304 test runs (after adding four hardware effects to MesenCE that it lacks).
- **Fast:** Kirby's Adventure emulates at about 740 FPS in Studio (Ryzen 9 8940HX).
- **286 mappers**, plus UNIF boards, Famicom Disk System, VS. System, NSF music and StudyBox.
- **All sound channels**, including the DMC and the expansion chips (these need a Studio flag, see [Sound](#sound)).
- Controllers, Four Score, Zapper, Arkanoid paddle, battery saves and save states.

> Version 2 has a new API and does not run scripts written for version 1, which stays available as
> [v1.6.0](https://github.com/vantoanvh/LuauNES/releases/tag/v1.6.0).

## Setup

1. Insert `NES.rbxm` from the [latest release](https://github.com/vantoanvh/LuauNES/releases/latest) into
   `ReplicatedStorage`.
2. Turn your ROM into a ModuleScript with the [converter](https://vantoanvh.github.io/LuauNES/) (keep **Buffer** turned
   on), and insert it as `ReplicatedStorage.Rom`. The module returns `{ FileName, Data }`.
3. Run the emulator from a client script:

```luau
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")

local Nes = require(ReplicatedStorage.Nes.Core)
local NewScreen = require(ReplicatedStorage.Nes.Roblox.Screen)
local NewAudio = require(ReplicatedStorage.Nes.Roblox.Audio)
local NewPlayer = require(ReplicatedStorage.Nes.Roblox.Player)

local Rom = require(ReplicatedStorage.Rom)
local Console = Nes.New(Rom.Data, { FileName = Rom.FileName })

local Screen = NewScreen()
script.Parent.Display.ImageContent = Screen.Content -- an ImageLabel

-- Controller bits
local Buttons = {
	[Enum.KeyCode.X] = 0x01, -- A
	[Enum.KeyCode.Z] = 0x02, -- B
	[Enum.KeyCode.RightShift] = 0x04, -- Select
	[Enum.KeyCode.Return] = 0x08, -- Start
	[Enum.KeyCode.Up] = 0x10,
	[Enum.KeyCode.Down] = 0x20,
	[Enum.KeyCode.Left] = 0x40,
	[Enum.KeyCode.Right] = 0x80,
}

local function OnInput(Input: InputObject)
	local Button = Buttons[Input.KeyCode]

	if Button then
		-- Port 0 is player 1, port 1 is player 2
		Console.SetButton(0, Button, Input.UserInputState == Enum.UserInputState.Begin)
	end
end

UserInputService.InputBegan:Connect(OnInput)
UserInputService.InputEnded:Connect(OnInput)

NewPlayer(Console, Screen, NewAudio(Console, SoundService)).Start()
```

The [Example](Example) folder is a complete player with keyboard, gamepad, touch and Zapper controls. `Example.rbxl` in
the release is the same as a place, ready to play with AccuracyCoin.

**Published games** need the Mesh / Image API setting turned on, because the screen is an `EditableImage`. Only publish
ROMs that you have the right to share.

### Parallel Luau

`NewPlayer` runs the frames in a parallel phase (`Heartbeat:ConnectParallel`) by default, which frees the main thread's
script time for the rest of the game; `{ Parallel = false }` runs them on the main thread. The script that creates the
console, the player and the controls should be a descendant of an `Actor`, because a console belongs to one Actor's Luau
VM (outside an Actor the callback simply runs in the serial phase). The player only runs the frames and mixes their sound
in the parallel phase; it switches back to the serial phase to write the screen and the sound (`Audio.Capture` and
`Audio.Present` are the two halves of `Audio.Play`). One console is still one thread, so this moves the work off the main
thread rather than splitting it. In the Example, the `Example` folder is an `Actor`; set the `Parallel` attribute of `Play`
to false to run it on the main thread.

## Sound

There are two ways to play the sound, and `NewAudio` picks the right one by itself.

### Exact sound, with the DMC (Studio only)

This streams the exact mix through `AudioStreamWriter`, which only works in Studio, outside Team Create, with the flag
**`FFlagEnableRealtimeScriptableAudio`** turned on:

1. In Studio's version folder (the one with `RobloxStudioBeta.exe`, such as
   `%LOCALAPPDATA%\Roblox\Versions\version-...`), create the folder `ClientSettings` with a file
   `ClientAppSettings.json`:

   ```json
   {
     "FFlagEnableRealtimeScriptableAudio": true
   }
   ```

2. Restart Studio. An update installs Studio into a new version folder, so the file has to be added again.

### Looping waveforms (published games, or Studio without the flag)

Looping waveforms follow each sound channel. Without this file there is no sound at all where streaming does not work:

1. Upload `NesWaveforms.wav` from the [latest release](https://github.com/vantoanvh/LuauNES/releases/latest) to Roblox.
2. Pass its asset id: `NewAudio(Console, SoundService, "rbxassetid://...")`.

The loops are an approximation. They leave out the DMC (sampled drums and voices) and the expansion chips other than
the MMC5's, VRC6's and Sunsoft 5B's. To hear them in Studio with the flag on, pass `true` as the fourth argument.

## API

`Nes.New(Rom, Options)` takes the ROM file as a `buffer` and powers the console on. Every option can be left out.

| Option | Meaning |
|---|---|
| `FileName` | The ROM's file name; helps to detect the region |
| `Region` | `"Ntsc"`, `"Pal"` or `"Dendy"`; detected by default |
| `Ports` | Devices on ports 1 and 2, such as `{ "Controller", "Zapper" }` |
| `Battery` | Save data from `GetBattery` |
| `FdsBios` | `disksys.rom`, for disk games |

| Console function | Meaning |
|---|---|
| `RunFrame(Draw?)` | Emulates one frame; `false` skips drawing it |
| `GetScreenBuffer()` | The 256x240 RGBA frame |
| `SetButton(Port, Mask, Pressed)` | Presses or releases controller buttons |
| `SetZapper(Port, X, Y, Trigger)` | Aims the Zapper; `nil` aims off screen |
| `Reset()`, `PowerCycle()` | Happen before the next frame |
| `GetBattery()` | The battery-backed memory to store, or `nil` |
| `SaveState()`, `LoadState(State)` | Save states, as buffers |

Every option and function is documented in [Console.luau](Source/Core/Console.luau). `Player` is optional: a script can
call `RunFrame` itself, but must then take or drop the sound every frame (`Audio.Play` or `Console.DropAudio`).

<details>
<summary>Supported mappers (286)</summary>

0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 82, 83, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 99, 101, 103, 104, 105, 106, 107, 108, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 123, 125, 126, 132, 133, 134, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 162, 163, 164, 165, 166, 167, 168, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 182, 183, 184, 185, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 221, 222, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 238, 240, 241, 242, 243, 244, 245, 246, 249, 250, 252, 253, 254, 255, 258, 259, 260, 261, 262, 263, 264, 265, 266, 268, 274, 283, 284, 285, 286, 287, 288, 289, 290, 292, 298, 299, 300, 301, 302, 303, 304, 305, 306, 307, 309, 312, 313, 314, 319, 320, 323, 324, 325, 328, 329, 331, 332, 333, 336, 346, 348, 349, 366, 487, 513, 518, 519, 521, 522, 529, 530, 552, 682
</details>

## Building

The tools run with [lute](https://github.com/luau-lang/lute) from the repository root.

| Command | Result |
|---|---|
| `lute run Tools/BakeRom.luau <rom>` | Puts a ROM into the example (not committed) |
| `lute run Tools/MakeModel.luau` | `Build/Nes.rbxmx`, `Build/Example.rbxmx` and the place `Build/Example.rbxlx` |
| `lute run Tools/MakeWaveforms.luau` | `Build/NesWaveforms.wav` |
| `lute run Tools/Verify.luau` | Compares every test run with MesenCE's recorded hashes |

`Verify` needs the test ROMs, which are not in this repository: [Cases.luau](Tests/Cases.luau) lists them, and they go
into `Roms`. `Oracle` holds the host and patch that record MesenCE's hashes.

## Credits and license

LuauNES is licensed under the [GPL-3.0](LICENSE), because it is a port of MesenCE. A game that includes it has to follow
that license too.

- [MesenCE](https://github.com/nesdev-org/MesenCE) and [Mesen](https://github.com/SourMesen/Mesen2) by Sour and
  contributors
- [TriCNES](https://github.com/100thCoin/TriCNES) and AccuracyCoin by Chris Siebert (100th_Coin), for hardware
  behavior beyond MesenCE
- blip_buf by Shay Green, emu2413 by Mitsutaka Okazaki and ymfm by Aaron Giles; see
  [THIRD-PARTY-NOTICES](THIRD-PARTY-NOTICES.md)
