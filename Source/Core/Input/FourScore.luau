--!optimize 2
--!native

--[[
	NES Four Score on port 1, a port of MesenCE's FourScore (a ControllerHub of 4 standard controllers):
	each of $4016/$4017 shifts out 8 bits of player 1/2, then 8 bits of player 3/4, then the signature
	($10 on $4016, $20 on $4017, LSB first), then 1s.

	Owned State
		Players: the 4 controllers (port 0: the hub reads them at $4016).
		Signature/SignatureCounter: per port, the signature being shifted and the reads left before it.
]]

const NewStandardController = require("./StandardController")

export type FourScore = {
	Port: number,
	Kind: string,
	-- Movie record: one byte of buttons per player
	LoadRecord: (Data: buffer, Offset: number) -> (),
	LoadLive: () -> (),
	ClearState: () -> (),
	Reset: () -> (),
	ReadRam: (Address: number) -> number,
	WriteRam: (Address: number, Value: number) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	-- Player 0-3
	SetLiveButtons: (Player: number, Mask: number) -> (),
	GetLiveButtons: (Player: number) -> number,
}

const function NewFourScore(): FourScore
	const Players = {
		[0] = NewStandardController(0),
		NewStandardController(0),
		NewStandardController(0),
		NewStandardController(0),
	}
	const Signature = { [0] = 0, 0 }
	const SignatureCounter = { [0] = 0, 0 }
	local Strobe = false

	const function RefreshStateBuffer()
		-- Signatures $10 and $20 in reversed bit order
		Signature[0] = 0x08
		Signature[1] = 0x04
		SignatureCounter[0] = 16
		SignatureCounter[1] = 16
	end

	const function LoadRecord(Data: buffer, Offset: number)
		for Player = 0, 3 do
			Players[Player].LoadRecord(Data, Offset + Player)
		end
	end

	const function LoadLive()
		for Player = 0, 3 do
			Players[Player].LoadLive()
		end
	end

	const function ClearState()
		for Player = 0, 3 do
			Players[Player].ClearState()
		end
	end

	const function Reset()
		for Player = 0, 3 do
			Players[Player].Reset()
		end
		Signature[0] = 0
		Signature[1] = 0
		SignatureCounter[0] = 0
		SignatureCounter[1] = 0
		Strobe = false
	end

	const function ReadRam(Address: number): number
		if Strobe then
			RefreshStateBuffer()
		end

		local Index = Address - 0x4016
		local Output: number

		if SignatureCounter[Index] > 0 then
			SignatureCounter[Index] -= 1
			if SignatureCounter[Index] < 8 then
				Index += 2
			end
			Output = Players[Index].ReadRam(0x4016)
		else
			Output = Signature[Index] % 0x2
			Signature[Index] = bit32.rshift(Signature[Index], 1) + 0x80
		end

		return Output % 0x2
	end

	const function WriteRam(Address: number, Value: number)
		const Bit = Value % 0x2
		const PreviousStrobe = Strobe
		Strobe = Bit == 1
		if PreviousStrobe and not Strobe then
			RefreshStateBuffer()
		end
		for Player = 0, 3 do
			Players[Player].WriteRam(Address, Bit)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if Strobe then 1 else 0)
		for Player = 0, 3 do
			Players[Player].Serialize(Write)
		end
		Write(Signature[0])
		Write(Signature[1])
		Write(SignatureCounter[0])
		Write(SignatureCounter[1])
	end

	const function Deserialize(Read: () -> number)
		Strobe = Read() ~= 0
		for Player = 0, 3 do
			Players[Player].Deserialize(Read)
		end
		Signature[0] = Read()
		Signature[1] = Read()
		SignatureCounter[0] = Read()
		SignatureCounter[1] = Read()
	end

	const function SetLiveButtons(Player: number, Mask: number)
		Players[Player].SetLiveButtons(Mask)
	end

	const function GetLiveButtons(Player: number): number
		return Players[Player].GetLiveButtons()
	end

	return {
		Port = 0,
		Kind = "FourScore",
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
	}
end

return NewFourScore
