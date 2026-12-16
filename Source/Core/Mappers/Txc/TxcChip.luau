--!optimize 2

--[[
	The TXC/JV001 bank logic chip shared by TXC and Sachen boards, a port of MesenCE's TxcChip: an
	accumulator written through $4100-$4103 (increment, invert, staging, inverter) and latched to the
	output by writes to $8000-$FFFF.
]]

export type TxcChip = {
	Read: () -> number,
	Write: (Address: number, Value: number) -> (),
	GetOutput: () -> number,
	GetY: () -> boolean,
	GetInvertFlag: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function NewTxcChip(IsJv001: boolean): TxcChip
	const Mask = if IsJv001 then 0x0F else 0x07
	const InverseMask = 0xFF - Mask

	local Accumulator = 0
	local Inverter = 0
	local Staging = 0
	local Output = 0
	local Increase = false
	local YFlag = false
	local Invert = IsJv001

	const function Read(): number
		const Value = bit32.bor(bit32.band(Accumulator, Mask), bit32.band(bit32.bxor(Inverter, if Invert then 0xFF else 0), InverseMask))
		YFlag = not Invert or bit32.btest(Value, 0x10)
		return Value
	end

	const function Write(Address: number, Value: number)
		if Address < 0x8000 then
			const Register = bit32.band(Address, 0xE103)
			if Register == 0x4100 then
				if Increase then
					Accumulator = (Accumulator + 1) % 0x100
				else
					Accumulator = bit32.bxor(bit32.bor(bit32.band(Accumulator, InverseMask), bit32.band(Staging, Mask)), if Invert then 0xFF else 0)
				end
			elseif Register == 0x4101 then
				Invert = bit32.btest(Value, 0x01)
			elseif Register == 0x4102 then
				Staging = bit32.band(Value, Mask)
				Inverter = bit32.band(Value, InverseMask)
			elseif Register == 0x4103 then
				Increase = bit32.btest(Value, 0x01)
			end
		elseif IsJv001 then
			Output = bit32.bor(bit32.band(Accumulator, 0x0F), bit32.band(Inverter, 0xF0))
		else
			Output = bit32.bor(bit32.band(Accumulator, 0x0F), bit32.band(Inverter, 0x08) * 2)
		end

		YFlag = not Invert or bit32.btest(Value, 0x10)
	end

	const function GetOutput(): number
		return Output
	end

	const function GetY(): boolean
		return YFlag
	end

	const function GetInvertFlag(): boolean
		return Invert
	end

	const function Serialize(WriteValue: (Value: number) -> ())
		WriteValue(Accumulator)
		WriteValue(if Invert then 1 else 0)
		WriteValue(Inverter)
		WriteValue(Staging)
		WriteValue(Output)
		WriteValue(if Increase then 1 else 0)
		WriteValue(if YFlag then 1 else 0)
	end

	const function Deserialize(ReadValue: () -> number)
		Accumulator = ReadValue()
		Invert = ReadValue() ~= 0
		Inverter = ReadValue()
		Staging = ReadValue()
		Output = ReadValue()
		Increase = ReadValue() ~= 0
		YFlag = ReadValue() ~= 0
	end

	return {
		Read = Read,
		Write = Write,
		GetOutput = GetOutput,
		GetY = GetY,
		GetInvertFlag = GetInvertFlag,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return NewTxcChip
