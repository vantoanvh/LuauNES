--!optimize 2
--!native

--[[
	NES Zapper, a port of MesenCE's Zapper and VsZapper: the trigger and a light sensor that sees a bright
	pixel at the aimed position drawn during the last 20 scanlines.
	On a controller port (or the Famicom expansion port, read at $4017) it reports bit 3 = no light and
	bit 4 = trigger; the VS. System's Zapper shifts out a report instead (bit 4 always set, bit 6 light,
	bit 7 trigger), reloaded while strobe is high and on its falling edge.

	Owned State
		Live: the aim and trigger set through the API, taken on each poll unless a movie is playing.
		X/Y: the aim of the last poll (-1 off-screen); Trigger: the trigger of the last poll.
]]

-- MesenCE's ExpDevicePort
const ExpansionPort = 4

export type Zapper = {
	Port: number,
	Kind: string,
	-- Movie record: X (0-255), Y (0-239; 240-255 aim off-screen), flags (bit 0 trigger)
	LoadRecord: (Data: buffer, Offset: number) -> (),
	LoadLive: () -> (),
	ClearState: () -> (),
	Reset: () -> (),
	ReadRam: (Address: number) -> number,
	WriteRam: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	-- X/Y nil: off-screen
	SetLive: (X: number?, Y: number?, Trigger: boolean) -> (),
}

-- DetectLight(X, Y): whether the sensor sees light aimed at an on-screen pixel now
const function NewZapper(Port: number, IsVs: boolean, DetectLight: (X: number, Y: number) -> boolean): Zapper
	local LiveX = -1
	local LiveY = -1
	local LiveTrigger = false
	local X = -1
	local Y = -1
	local Trigger = false
	-- VS. System Zapper
	local Strobe = false
	local StateBuffer = 0

	const function IsLightFound(): boolean
		return X >= 0 and Y >= 0 and DetectLight(X, Y)
	end

	const function LoadRecord(Data: buffer, Offset: number)
		const RecordY = buffer.readu8(Data, Offset + 1)
		if RecordY < 240 then
			X = buffer.readu8(Data, Offset)
			Y = RecordY
		else
			X = -1
			Y = -1
		end
		Trigger = bit32.btest(buffer.readu8(Data, Offset + 2), 0x01)
	end

	const function LoadLive()
		X = LiveX
		Y = LiveY
		Trigger = LiveTrigger
	end

	-- MesenCE's cleared state: coordinates 0, 0
	const function ClearState()
		X = 0
		Y = 0
		Trigger = false
	end

	const function Reset()
		ClearState()
		Strobe = false
		StateBuffer = 0
	end

	const function RefreshStateBuffer()
		StateBuffer = 0x10 + (if IsLightFound() then 0x40 else 0) + (if Trigger then 0x80 else 0)
	end

	const function ReadRam(Address: number): number
		if IsVs then
			if Address - 0x4016 ~= Port then
				return 0
			end
			if Strobe then
				RefreshStateBuffer()
			end
			const Output = StateBuffer % 0x2
			StateBuffer = bit32.rshift(StateBuffer, 1)
			return Output
		end

		if (Port == ExpansionPort and Address == 0x4017) or Address - 0x4016 == Port then
			return (if IsLightFound() then 0 else 0x08) + (if Trigger then 0x10 else 0)
		end

		return 0
	end

	const function WriteRam(_Address: number, Value: number)
		if IsVs then
			const PreviousStrobe = Strobe
			Strobe = bit32.btest(Value, 0x01)
			if PreviousStrobe and not Strobe then
				RefreshStateBuffer()
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(X)
		Write(Y)
		Write(if Trigger then 1 else 0)
		Write(if Strobe then 1 else 0)
		Write(StateBuffer)
	end

	const function Deserialize(Read: () -> number)
		X = Read()
		Y = Read()
		Trigger = Read() ~= 0
		Strobe = Read() ~= 0
		StateBuffer = Read()
	end

	const function SetLive(NewX: number?, NewY: number?, NewTrigger: boolean)
		if NewX and NewY and NewX >= 0 and NewX < 256 and NewY >= 0 and NewY < 240 then
			LiveX = NewX // 1
			LiveY = NewY // 1
		else
			LiveX = -1
			LiveY = -1
		end
		LiveTrigger = NewTrigger
	end

	return {
		Port = Port,
		Kind = "Zapper",
		LoadRecord = LoadRecord,
		LoadLive = LoadLive,
		ClearState = ClearState,
		Reset = Reset,
		ReadRam = ReadRam,
		WriteRam = WriteRam,
		Serialize = Serialize,
		Deserialize = Deserialize,
		SetLive = SetLive,
	}
end

return NewZapper
