--!optimize 2
--!native

--[[
	Controller ports, a port of MesenCE's NesControlManager for an NES-001: the devices on ports 1 and 2 and
	the Famicom expansion port, input polling (once per frame and at power on), $4016/$4017 reads with the
	open bus mask and repeated-read filter, and $4016 writes delayed to the next PUT cycle. The VS. System's
	control manager (VsControlManager) builds on it.

	Owned State
		Devices: one per occupied slot (port 1, port 2, expansion), each with its live input (set through
			the API, taken on each poll unless a movie is playing) and the input of its last poll.
		SubButtons: live buttons of ports 3 and 4 (the VS DualSystem's sub console), and as last polled.
		Movie: the playing movie; its row for each poll replaces live input (MesenCE's input provider).
]]

const Movie = require("./Movie")
const NewStandardController = require("./Input/StandardController")
const NewFourScore = require("./Input/FourScore")
const NewZapper = require("./Input/Zapper")
const NewArkanoidController = require("./Input/ArkanoidController")

-- NES-001: the top 3 bits of $4016/$4017 are not driven
const Nes001OpenBusMask = 0xE0
-- MesenCE's ExpDevicePort
const ExpansionPort = 4

export type Device = {
	-- 0 ($4016), 1 ($4017) or 4 (expansion)
	Port: number,
	Kind: string,
	-- This poll's input from the device's record in a movie row
	LoadRecord: (Data: buffer, Offset: number) -> (),
	-- This poll's input from the live input
	LoadLive: () -> (),
	-- No input (a movie past its end)
	ClearState: () -> (),
	-- A fresh device
	Reset: () -> (),
	ReadRam: (Address: number) -> number,
	WriteRam: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

export type Environment = {
	-- Device kinds of port 1, port 2 and the expansion port: "None", "Controller", "Zapper", "Arkanoid",
	-- "FourScore" (port 1 only, port 2 empty); a missing entry is "None"
	Ports: { string },
	GetCycleCount: () -> number,
	GetOpenBus: () -> number,
	-- Whether a Zapper aimed at the pixel sees light now
	DetectLight: (X: number, Y: number) -> boolean,
	-- Zappers are the VS. System's (MesenCE's VsZapper)
	VsZapper: boolean?,
	-- The EPSM's $4016 write protocol, called with the open bus value and the written value
	WriteEpsm: ((DataBus: number, OutPins: number) -> ())?,
	-- Bits of $4016/$4017 reads left to the open bus (NES-001 when absent)
	OpenBusMask: number?,
	-- Replaces live input (and the movie) as the source of the controllers' buttons on a poll (port 0-1)
	ReadInput: ((Port: number) -> number)?,
	-- Changes the polled buttons of the controllers on ports 0 and 1
	RemapButtons: ((Buttons: { [number]: number }) -> ())?,
	-- Every poll starts from fresh devices (MesenCE's VS DualSystem recreates them)
	ResetDevicesOnPoll: boolean?,
}

export type ControlManager = {
	Poll: () -> (),
	Read: (Address: number) -> number,
	Write: (Address: number, Value: number) -> (),
	HasPendingWrites: () -> boolean,
	ProcessWrites: () -> (),
	GetJoypadOpenBusMask: (Port: number) -> number,
	-- Port 0-3: the controllers on ports 1-2, a Four Score's players 1-4, or the VS DualSystem's ports 3-4;
	-- ignored when the port has no controller
	SetButtons: (Port: number, Mask: number) -> (),
	GetButtons: (Port: number) -> number,
	-- Port 0-1, or 2 for the expansion port; ignored without that device there
	SetZapper: (Port: number, X: number?, Y: number?, Trigger: boolean) -> (),
	SetArkanoid: (Port: number, Position: number?, Button: boolean) -> (),
	PlayMovie: (Parsed: Movie.Movie?) -> (),
	GetPollCounter: () -> number,
	SetPollCounter: (Value: number) -> (),
	-- The buttons of port 2 or 3 at the last poll
	GetPolledButtons: (Port: number) -> number,
	-- The system bits (Movie.SystemReset, Movie.SystemPower) of the last poll's movie row
	GetSystemActions: () -> number,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewControlManager(Env: Environment): ControlManager
	const Devices: { Device } = {}
	-- Each device's slot: 0 port 1, 1 port 2, 2 expansion
	const DeviceSlots: { number } = {}
	const Controllers: { [number]: NewStandardController.StandardController } = {}
	const Zappers: { [number]: NewZapper.Zapper } = {}
	const Arkanoids: { [number]: NewArkanoidController.ArkanoidController } = {}
	local FourScore: NewFourScore.FourScore? = nil

	for Slot = 0, 2 do
		const Kind = Env.Ports[Slot + 1] or "None"
		const Port = if Slot == 2 then ExpansionPort else Slot
		local Device: Device? = nil

		if Kind == "Controller" and Slot < 2 then
			const Controller = NewStandardController(Port)
			Controllers[Slot] = Controller
			Device = Controller
		elseif Kind == "FourScore" and Slot == 0 then
			if Env.Ports[2] and Env.Ports[2] ~= "None" then
				error("a Four Score on port 1 requires port 2 to be empty")
			end
			const Hub = NewFourScore()
			FourScore = Hub
			Device = Hub
		elseif Kind == "Zapper" then
			const Zapper = NewZapper(Port, Env.VsZapper == true and Slot < 2, Env.DetectLight)
			Zappers[Slot] = Zapper
			Device = Zapper
		elseif Kind == "Arkanoid" then
			const Arkanoid = NewArkanoidController(Port)
			Arkanoids[Slot] = Arkanoid
			Device = Arkanoid
		elseif Kind ~= "None" then
			error(`unsupported input device '{Kind}' on {if Slot == 2 then "the expansion port" else `port {Slot + 1}`}`)
		end

		if Device then
			table.insert(Devices, Device)
			table.insert(DeviceSlots, Slot)
		end
	end

	const WriteEpsm = Env.WriteEpsm
	const OpenBusMask = Env.OpenBusMask or Nes001OpenBusMask
	const ReadInput = Env.ReadInput
	const RemapButtons = Env.RemapButtons
	const ResetDevicesOnPoll = Env.ResetDevicesOnPoll == true
	const RemapControllers = RemapButtons ~= nil and Controllers[0] ~= nil and Controllers[1] ~= nil
	const RemappedButtons = { [0] = 0, 0 }
	const SubButtons = { [2] = 0, [3] = 0 }
	const PolledSubButtons = { [2] = 0, [3] = 0 }
	const PreviousReadCycle: { number } = table.create(#Devices, 0)
	const PreviousReadValue: { number } = table.create(#Devices, 0)
	local PollCounter = 0
	local SystemActions = 0
	local PreviousReadAddress = 0
	local WriteAddress = 0
	local WriteValue = 0
	local WritePending = 0
	local PlayingMovie: Movie.Movie? = nil

	-- MesenCE's UpdateInputState (with UpdateControlDevices)
	const function Poll()
		if ResetDevicesOnPoll then
			for Index, Device in Devices do
				Device.Reset()
				PreviousReadCycle[Index] = 0
				PreviousReadValue[Index] = 0
			end
		end

		const Playing = PlayingMovie
		const RowOffset = if Playing and PollCounter < Playing.RowCount then Movie.RowOffset(Playing, PollCounter) else -1

		for Index, Device in Devices do
			const Slot = DeviceSlots[Index]
			const Controller = Controllers[Slot]

			if ReadInput and Controller then
				Controller.SetButtons(ReadInput(Slot))
			elseif Playing then
				if RowOffset >= 0 then
					const RecordOffset = if Slot == 0 then Playing.Port1Offset elseif Slot == 1 then Playing.Port2Offset else Playing.ExpansionOffset
					Device.LoadRecord(Playing.Data, RowOffset + RecordOffset)
				else
					Device.ClearState()
				end
			else
				Device.LoadLive()
			end
		end

		for Port = 2, 3 do
			PolledSubButtons[Port] = if Playing then 0 else SubButtons[Port]
		end

		SystemActions = if RowOffset >= 0 then buffer.readu8((Playing :: Movie.Movie).Data, RowOffset) else 0

		if RemapButtons and RemapControllers then
			const First = Controllers[0]
			const Second = Controllers[1]
			RemappedButtons[0] = First.GetButtons()
			RemappedButtons[1] = Second.GetButtons()
			RemapButtons(RemappedButtons)
			First.SetButtons(RemappedButtons[0])
			Second.SetButtons(RemappedButtons[1])
		end

		PollCounter += 1
	end

	const function Read(Address: number): number
		local Value = bit32.band(Env.GetOpenBus(), OpenBusMask)
		const CpuCycle = Env.GetCycleCount()

		for Index, Device in Devices do
			-- Repeated reads of the same port on consecutive cycles see the same value
			local DeviceValue = PreviousReadValue[Index]

			if PreviousReadAddress ~= Address or PreviousReadCycle[Index] < CpuCycle - 1 then
				DeviceValue = Device.ReadRam(Address)
			end

			PreviousReadCycle[Index] = CpuCycle
			PreviousReadValue[Index] = DeviceValue
			Value = bit32.bor(Value, DeviceValue)
		end

		PreviousReadAddress = Address

		return Value
	end

	-- The OUT pins update at the start of the next PUT cycle
	const function Write(Address: number, Value: number)
		WriteAddress = Address
		WriteValue = Value
		WritePending = if bit32.btest(Env.GetCycleCount(), 0x01) then 1 else 2
	end

	const function HasPendingWrites(): boolean
		return WritePending ~= 0
	end

	const function ProcessWrites()
		if WritePending ~= 0 then
			WritePending -= 1

			if WritePending == 0 then
				if WriteEpsm and WriteAddress == 0x4016 then
					WriteEpsm(Env.GetOpenBus(), WriteValue)
				end

				for _, Device in Devices do
					Device.WriteRam(WriteAddress, WriteValue)
				end
			end
		end
	end

	const function GetJoypadOpenBusMask(_Port: number): number
		return OpenBusMask
	end

	const function SetButtons(Port: number, Mask: number)
		if const Hub = FourScore then
			if Port >= 0 and Port <= 3 then
				Hub.SetLiveButtons(Port, Mask)
			end
		elseif Port == 2 or Port == 3 then
			SubButtons[Port] = Mask
		elseif const Controller = Controllers[Port] then
			Controller.SetLiveButtons(Mask)
		end
	end

	const function GetButtons(Port: number): number
		if const Hub = FourScore then
			return if Port >= 0 and Port <= 3 then Hub.GetLiveButtons(Port) else 0
		elseif Port == 2 or Port == 3 then
			return SubButtons[Port]
		elseif const Controller = Controllers[Port] then
			return Controller.GetLiveButtons()
		end
		return 0
	end

	const function SetZapper(Port: number, X: number?, Y: number?, Trigger: boolean)
		if const Zapper = Zappers[Port] then
			Zapper.SetLive(X, Y, Trigger)
		end
	end

	const function SetArkanoid(Port: number, Position: number?, Button: boolean)
		if const Arkanoid = Arkanoids[Port] then
			Arkanoid.SetLive(Position, Button)
		end
	end

	const function PlayMovie(Parsed: Movie.Movie?)
		PlayingMovie = Parsed
	end

	const function GetPollCounter(): number
		return PollCounter
	end

	const function SetPollCounter(Value: number)
		PollCounter = Value
	end

	const function GetPolledButtons(Port: number): number
		return PolledSubButtons[Port]
	end

	const function GetSystemActions(): number
		return SystemActions
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PollCounter)
		Write(SystemActions)
		Write(PreviousReadAddress)
		Write(WriteAddress)
		Write(WriteValue)
		Write(WritePending)
		Write(PolledSubButtons[2])
		Write(PolledSubButtons[3])
		for Index, Device in Devices do
			Write(PreviousReadCycle[Index])
			Write(PreviousReadValue[Index])
			Device.Serialize(Write)
		end
	end

	const function Deserialize(Read: () -> number)
		PollCounter = Read()
		SystemActions = Read()
		PreviousReadAddress = Read()
		WriteAddress = Read()
		WriteValue = Read()
		WritePending = Read()
		PolledSubButtons[2] = Read()
		PolledSubButtons[3] = Read()
		for Index, Device in Devices do
			PreviousReadCycle[Index] = Read()
			PreviousReadValue[Index] = Read()
			Device.Deserialize(Read)
		end
	end

	return {
		Poll = Poll,
		Read = Read,
		Write = Write,
		HasPendingWrites = HasPendingWrites,
		ProcessWrites = ProcessWrites,
		GetJoypadOpenBusMask = GetJoypadOpenBusMask,
		SetButtons = SetButtons,
		GetButtons = GetButtons,
		SetZapper = SetZapper,
		SetArkanoid = SetArkanoid,
		PlayMovie = PlayMovie,
		GetPollCounter = GetPollCounter,
		SetPollCounter = SetPollCounter,
		GetPolledButtons = GetPolledButtons,
		GetSystemActions = GetSystemActions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewControlManager
