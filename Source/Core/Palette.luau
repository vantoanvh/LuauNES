--!optimize 2

--[[
	Display colors for the PPU's 9-bit pixels (palette index in bits 0-5, emphasis in bits 6-8), from
	MesenCE's default 2C02 palette and its emphasis rule (NesDefaultVideoFilter::GenerateFullColorPalette).

	BuildRgbaTable returns a buffer of 512 uint32 entries holding R, G, B, A bytes in memory order, the
	pixel layout EditableImage:WritePixelsBuffer expects.
	BuildLightTable returns, per palette index, whether a Zapper sees the color as light (MesenCE's
	GetDefaultPixelBrightness: R + G + B of the 2C02 color the PPU model shows, at least 85).
]]

-- MesenCE's default palette (0xAARRGGBB)
const DefaultPalette = {
	0xFF666666, 0xFF002A88, 0xFF1412A7, 0xFF3B00A4, 0xFF5C007E, 0xFF6E0040, 0xFF6C0600, 0xFF561D00, 0xFF333500, 0xFF0B4800, 0xFF005200, 0xFF004F08, 0xFF00404D, 0xFF000000, 0xFF000000, 0xFF000000,
	0xFFADADAD, 0xFF155FD9, 0xFF4240FF, 0xFF7527FE, 0xFFA01ACC, 0xFFB71E7B, 0xFFB53120, 0xFF994E00, 0xFF6B6D00, 0xFF388700, 0xFF0C9300, 0xFF008F32, 0xFF007C8D, 0xFF000000, 0xFF000000, 0xFF000000,
	0xFFFFFEFF, 0xFF64B0FF, 0xFF9290FF, 0xFFC676FF, 0xFFF36AFF, 0xFFFE6ECC, 0xFFFE8170, 0xFFEA9E22, 0xFFBCBE00, 0xFF88D800, 0xFF5CE430, 0xFF45E082, 0xFF48CDDE, 0xFF4F4F4F, 0xFF000000, 0xFF000000,
	0xFFFFFEFF, 0xFFC0DFFF, 0xFFD3D2FF, 0xFFE8C8FF, 0xFFFBC2FF, 0xFFFEC4EA, 0xFFFECCC5, 0xFFF7D8A5, 0xFFE4E594, 0xFFCFEF96, 0xFFBDF4AB, 0xFFB3F3CC, 0xFFB5EBF2, 0xFFB8B8B8, 0xFF000000, 0xFF000000,
}

const EmphasisAttenuation = 0.84

-- MesenCE's palette index remap per PPU model (PpuModel order), used by the Zapper's brightness check
const PaletteLuts = {
	-- 2C02
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63 },
	-- 2C03
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
	-- 2C04-0001
	{ 53, 35, 22, 34, 28, 9, 29, 21, 32, 0, 39, 5, 4, 40, 8, 32, 33, 62, 31, 41, 60, 50, 54, 18, 63, 43, 46, 30, 61, 45, 36, 1, 14, 49, 51, 42, 44, 12, 27, 20, 46, 7, 52, 6, 19, 2, 38, 46, 46, 25, 16, 10, 57, 3, 55, 23, 15, 17, 11, 13, 56, 37, 24, 58 },
	-- 2C04-0002
	{ 46, 39, 24, 57, 58, 37, 28, 49, 22, 19, 56, 52, 32, 35, 60, 11, 15, 33, 6, 61, 27, 41, 30, 34, 29, 36, 14, 43, 50, 8, 46, 3, 4, 54, 38, 51, 17, 31, 16, 2, 20, 63, 0, 9, 18, 46, 40, 32, 62, 13, 42, 23, 12, 1, 21, 25, 46, 44, 7, 55, 53, 5, 10, 45 },
	-- 2C04-0003
	{ 20, 37, 58, 16, 11, 32, 49, 9, 1, 46, 54, 8, 21, 61, 62, 60, 34, 28, 5, 18, 25, 24, 23, 27, 0, 3, 46, 2, 22, 6, 52, 53, 35, 15, 14, 55, 13, 39, 38, 32, 41, 4, 33, 36, 17, 45, 46, 31, 44, 30, 57, 51, 7, 42, 40, 29, 10, 46, 50, 56, 19, 43, 63, 12 },
	-- 2C04-0004
	{ 24, 3, 28, 40, 46, 53, 1, 23, 16, 31, 42, 14, 54, 55, 11, 57, 37, 30, 18, 52, 46, 29, 6, 38, 62, 27, 34, 25, 4, 46, 58, 33, 5, 10, 7, 2, 19, 20, 0, 21, 12, 61, 17, 15, 13, 56, 45, 36, 51, 32, 8, 22, 63, 43, 32, 60, 46, 39, 35, 49, 41, 50, 44, 9 },
	-- 2C05-01
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
	-- 2C05-02
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
	-- 2C05-03
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
	-- 2C05-04
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
	-- 2C05-05
	{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 15, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 15, 62, 63 },
}

const function BuildRgbaTable(): buffer
	const Table = buffer.create(512 * 4)
	for Emphasis = 0, 7 do
		for Index = 0, 63 do
			const Argb = DefaultPalette[Index + 1]
			local Red = bit32.rshift(Argb, 16) % 0x100
			local Green = bit32.rshift(Argb, 8) % 0x100
			local Blue = Argb % 0x100

			-- Emphasis does not affect columns $xE and $xF
			if Emphasis ~= 0 and Index % 0x10 <= 0x0D then
				if bit32.btest(Emphasis, 0x01) then
					Green *= EmphasisAttenuation
					Blue *= EmphasisAttenuation
				end
				if bit32.btest(Emphasis, 0x02) then
					Red *= EmphasisAttenuation
					Blue *= EmphasisAttenuation
				end
				if bit32.btest(Emphasis, 0x04) then
					Red *= EmphasisAttenuation
					Green *= EmphasisAttenuation
				end
			end

			const Rgba = bit32.bor(math.modf(Red), bit32.lshift(math.modf(Green), 8), bit32.lshift(math.modf(Blue), 16), 0xFF000000)
			buffer.writeu32(Table, (bit32.lshift(Emphasis, 6) + Index) * 4, Rgba)
		end
	end
	return Table
end

-- Model: MesenCE's PpuModel (0 2C02, 1 2C03, 2-5 2C04, 6-10 2C05)
const function BuildLightTable(Model: number): { [number]: boolean }
	const Lut = PaletteLuts[Model + 1]
	const Table: { [number]: boolean } = {}
	for Index = 0, 63 do
		const Argb = DefaultPalette[Lut[Index + 1] + 1]
		const Brightness = bit32.rshift(Argb, 16) % 0x100 + bit32.rshift(Argb, 8) % 0x100 + Argb % 0x100
		Table[Index] = Brightness >= 85
	end
	return Table
end

return {
	BuildRgbaTable = BuildRgbaTable,
	BuildLightTable = BuildLightTable,
}
