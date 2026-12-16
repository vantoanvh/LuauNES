--!optimize 2
--!native

--[[
	CRC-32 (IEEE 802.3, reflected, polynomial 0xEDB88320) over a buffer range.
]]

const Polynomial = 0xEDB88320

const Table: { number } = {}
for Index = 0, 255 do
	local Value = Index
	for _ = 1, 8 do
		if bit32.btest(Value, 1) then
			Value = bit32.bxor(bit32.rshift(Value, 1), Polynomial)
		else
			Value = bit32.rshift(Value, 1)
		end
	end
	Table[Index] = Value
end

-- CRC of Data[Offset, Offset + Length)
const function Crc32(Data: buffer, Offset: number, Length: number): number
	local Crc = 0xFFFFFFFF
	for Position = Offset, Offset + Length - 1 do
		Crc = bit32.bxor(Table[bit32.bxor(Crc, buffer.readu8(Data, Position)) % 0x100], bit32.rshift(Crc, 8))
	end
	return bit32.bnot(Crc)
end

return Crc32
