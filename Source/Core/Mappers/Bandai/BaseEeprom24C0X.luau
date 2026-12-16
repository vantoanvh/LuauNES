--!optimize 2

--[[
	The serial EEPROM interface shared by MesenCE's Eeprom24C01 and Eeprom24C02 (BaseEeprom24C0X): the
	bus state, the output bit, the bus modes and save-state serialization. A chip module supplies Write.

	Owned State
		RomData: 256 bytes (the 24C01 uses the first 128), zeroed at power on (MesenCE's fixed RAM state).
]]

export type State = {
	-- Bytes of RomData the chip has (128 or 256)
	Capacity: number,
	Mode: number,
	NextMode: number,
	ChipAddress: number,
	Address: number,
	Data: number,
	Counter: number,
	Output: number,
	PrevScl: number,
	PrevSda: number,
	RomData: buffer,
}

export type Eeprom = {
	State: State,
	Write: (Scl: number, Sda: number) -> (),
	Read: () -> number,
	WriteScl: (Scl: number) -> (),
	WriteSda: (Sda: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const BaseEeprom24C0X = {
	-- Mode
	Idle = 0,
	Address = 1,
	Read = 2,
	Write = 3,
	SendAck = 4,
	WaitAck = 5,
	ChipAddress = 6,
}

const RomDataSize = 256

function BaseEeprom24C0X.NewState(Capacity: number): State
	return {
		Capacity = Capacity,
		Mode = BaseEeprom24C0X.Idle,
		NextMode = BaseEeprom24C0X.Idle,
		ChipAddress = 0,
		Address = 0,
		Data = 0,
		Counter = 0,
		Output = 0,
		PrevScl = 0,
		PrevSda = 0,
		RomData = buffer.create(RomDataSize),
	}
end

-- Builds the chip around its state and its Write(scl, sda) bus handler
function BaseEeprom24C0X.Create(State: State, Write: (Scl: number, Sda: number) -> ()): Eeprom
	const RomData = State.RomData

	const function Read(): number
		return State.Output
	end

	const function WriteScl(Scl: number)
		Write(Scl, State.PrevSda)
	end

	const function WriteSda(Sda: number)
		Write(State.PrevScl, Sda)
	end

	const function Serialize(WriteValue: (Value: number) -> ())
		for Index = 0, RomDataSize - 1 do
			WriteValue(buffer.readu8(RomData, Index))
		end
		WriteValue(State.Mode)
		WriteValue(State.NextMode)
		WriteValue(State.ChipAddress)
		WriteValue(State.Address)
		WriteValue(State.Data)
		WriteValue(State.Counter)
		WriteValue(State.Output)
		WriteValue(State.PrevScl)
		WriteValue(State.PrevSda)
	end

	const function Deserialize(ReadValue: () -> number)
		for Index = 0, RomDataSize - 1 do
			buffer.writeu8(RomData, Index, ReadValue())
		end
		State.Mode = ReadValue()
		State.NextMode = ReadValue()
		State.ChipAddress = ReadValue()
		State.Address = ReadValue()
		State.Data = ReadValue()
		State.Counter = ReadValue()
		State.Output = ReadValue()
		State.PrevScl = ReadValue()
		State.PrevSda = ReadValue()
	end

	return {
		State = State,
		Write = Write,
		Read = Read,
		WriteScl = WriteScl,
		WriteSda = WriteSda,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return BaseEeprom24C0X
