--!optimize 2
--!native

--[[
	Arkanoid (Vaus) paddle, a port of MesenCE's ArkanoidController: an 8-bit position (clamped to $54-$F4)
	latched on the strobe's falling edge and shifted out inverted, MSB first, with the button. On a
	controller port: bit 4 = data, bit 3 = button; on the Famicom expansion port: $4017 bit 1 = data,
	$4016 bit 1 = button.

	Owned State
		Live: the position and button set through the API.
		Movement: the poll's position change, applied at the next strobe (MesenCE's mouse movement, consumed
			by the first refresh after a poll); Value: the paddle position; StateBuffer: the bits being shifted.
]]

-- MesenCE's ExpDevicePort
const ExpansionPort = 4
const MinimumValue = 0x54
const MaximumValue = 0xF4

export type ArkanoidController = {
	Port: number,
	Kind: string,
	-- Movie record: movement (signed 16-bit, little-endian), flags (bit 0 button)
	LoadRecord: (Data: buffer, Offset: number) -> (),
	LoadLive: () -> (),
	ClearState: () -> (),
	Reset: () -> (),
	ReadRam: (Address: number) -> number,
	WriteRam: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	-- Position: $54-$F4 (clamped); nil keeps the paddle where it is
	SetLive: (Position: number?, Button: boolean) -> (),
}

const function NewArkanoidController(Port: number): ArkanoidController
	local LivePosition: number? = nil
	local LiveButton = false
	local Movement = 0
	local Button = false
	local Value = (MaximumValue - MinimumValue) // 2
	local StateBuffer = 0
	local Strobe = false

	const function LoadRecord(Data: buffer, Offset: number)
		Movement = buffer.readi16(Data, Offset)
		Button = bit32.btest(buffer.readu8(Data, Offset + 2), 0x01)
	end

	-- The movement that takes the paddle to the live position at the next strobe
	const function LoadLive()
		Movement = if LivePosition then LivePosition - Value else 0
		Button = LiveButton
	end

	const function ClearState()
		Movement = 0
		Button = false
	end

	const function Reset()
		ClearState()
		Value = (MaximumValue - MinimumValue) // 2
		StateBuffer = 0
		Strobe = false
	end

	const function RefreshStateBuffer()
		Value = math.clamp(Value + Movement, MinimumValue, MaximumValue)
		Movement = 0
		StateBuffer = Value
	end

	const function ReadRam(Address: number): number
		local Output = 0

		if Port == ExpansionPort then
			if Address == 0x4016 then
				if Button then
					Output = 0x02
				end
			elseif Address == 0x4017 then
				Output = bit32.band(bit32.rshift(bit32.bnot(StateBuffer), 6), 0x02)
				StateBuffer = bit32.lshift(StateBuffer, 1)
			end
		elseif Address - 0x4016 == Port then
			Output = bit32.band(bit32.rshift(bit32.bnot(StateBuffer), 3), 0x10)
			StateBuffer = bit32.lshift(StateBuffer, 1)
			if Button then
				Output += 0x08
			end
		end

		return Output
	end

	const function WriteRam(_Address: number, NewValue: number)
		const PreviousStrobe = Strobe
		Strobe = bit32.btest(NewValue, 0x01)
		if PreviousStrobe and not Strobe then
			RefreshStateBuffer()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Movement)
		Write(if Button then 1 else 0)
		Write(Value)
		Write(StateBuffer)
		Write(if Strobe then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		Movement = Read()
		Button = Read() ~= 0
		Value = Read()
		StateBuffer = Read()
		Strobe = Read() ~= 0
	end

	const function SetLive(Position: number?, NewButton: boolean)
		LivePosition = if Position then math.clamp(Position // 1, MinimumValue, MaximumValue) else nil
		LiveButton = NewButton
	end

	return {
		Port = Port,
		Kind = "Arkanoid",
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

return NewArkanoidController
