--!optimize 2

--[[
	Decoded tile rows: entry (High * 256 + Low) * 2 holds the 8 two-bit pixels of a row's two bit planes as a
	uint16, leftmost pixel in bits 15-14. Shared by every PPU (read-only after load).
]]

const TilePatterns = buffer.create(65536 * 2)

for High = 0, 255 do
	for Low = 0, 255 do
		local Packed = 0

		for Bit = 7, 0, -1 do
			Packed = bit32.bor(bit32.lshift(Packed, 2), bit32.rshift(Low, Bit) % 0x2, bit32.lshift(bit32.rshift(High, Bit) % 0x2, 1))
		end

		buffer.writeu16(TilePatterns, (High * 256 + Low) * 2, Packed)
	end
end

return TilePatterns
