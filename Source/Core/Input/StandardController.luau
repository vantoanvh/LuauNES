--!optimize 2
--!native

--[[
	Standard NES controller, a port of MesenCE's NesController: an 8-bit report shifted out of $4016/$4017
	(A, B, Select, Start, Up, Down, Left, Right), reloaded while strobe is high and on its falling edge.

	Owned State
		Live: the buttons set through the API, taken on each poll unless a movie is playing.
		Buttons: the buttons of the last poll (MesenCE's device state); StateBuffer: the report being shifted.
]]

export type StandardController = {
	Port: number,
	Kind: string,
	-- Movie record: one byte of buttons
	LoadRecord: (Data: buffer, Offset: number) -> (),
	LoadLive: () -> (),
	ClearState: () -> (),
	-- A fresh device (MesenCE recreates the VS DualSystem's controllers on every poll)
	Reset: () -> (),
	ReadRam: (Address: number) -> number,
	WriteRam: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	SetLiveButtons: (Mask: number) -> (),
	GetLiveButtons: () -> number,
	GetButtons: () -> number,
	SetButtons: (Mask: number) -> (),
}

-- Port: 0 or 1 ($4016 or $4017); a Four Score's controllers are all port 0
const function NewStandardController(Port: number): StandardController
	local Live = 0
	local Buttons = 0
	local StateBuffer = 0
	local Strobe = false

	const function LoadRecord(Data: buffer, Offset: number)
		Buttons = buffer.readu8(Data, Offset)
	end

	const function LoadLive()
		Buttons = Live
	end

	const function ClearState()
		Buttons = 0
	end

	const function Reset()
		Buttons = 0
		StateBuffer = 0
		Strobe = false
	end

	const function ReadRam(Address: number): number
		if Address - 0x4016 ~= Port then
			return 0
		end
		if Strobe then
			StateBuffer = Buttons
		end
		const Output = StateBuffer % 0x2
		-- Authentic controllers return 1 after the 8 report bits
		StateBuffer = bit32.bor(bit32.rshift(StateBuffer, 1), 0x80)
		return Output
	end

	const function WriteRam(_Address: number, Value: number)
		const PreviousStrobe = Strobe
		Strobe = bit32.btest(Value, 0x01)
		if PreviousStrobe and not Strobe then
			StateBuffer = Buttons
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Buttons)
		Write(StateBuffer)
		Write(if Strobe then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		Buttons = Read()
		StateBuffer = Read()
		Strobe = Read() ~= 0
	end

	const function SetLiveButtons(Mask: number)
		Live = Mask
	end

	const function GetLiveButtons(): number
		return Live
	end

	const function GetButtons(): number
		return Buttons
	end

	const function SetButtons(Mask: number)
		Buttons = Mask
	end

	return {
		Port = Port,
		Kind = "Controller",
		LoadRecord = LoadRecord,
		LoadLive = LoadLive,
		ClearState = ClearState,
		Reset = Reset,
		ReadRam = ReadRam,
		WriteRam = WriteRam,
		Serialize = Serialize,
		Deserialize = Deserialize,
		SetLiveButtons = SetLiveButtons,
		GetLiveButtons = GetLiveButtons,
		GetButtons = GetButtons,
		SetButtons = SetButtons,
	}
end

return NewStandardController
