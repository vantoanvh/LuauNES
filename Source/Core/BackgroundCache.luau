--!optimize 2
--!native

--[[
	Drawn background lines, kept between frames: the PPU copies a line's pixels from here instead of drawing
	its tiles, and only lines whose tiles, pattern banks, pattern data or colors changed are drawn again.

	Owned State
		Strips: the four nametables as two stacked screens of 512x256 pixels in the PPU's output format, with
		the tile row (bit planes and palette) behind every 8 pixels; one line of one nametable is the unit drawn.
		What each line was drawn from: the contents of its nametable row, and a style (pattern table
		pages, CHR contents version and colors).

	Invariants
		A line is valid when its key matches the style in use and its row's version. Nametable rows are compared
		by content, at most once per epoch: the caller passes a new epoch whenever the CPU or a VRAM write may
		have run in between. Pattern pages must lie in CHR ROM or RAM, whose writes step Cart.ChrVersion.
]]

const Cartridge = require("./Cartridge")
const Palette = require("./Palette")
const TilePatterns = require("./TilePatterns")

export type BackgroundCache = {
	-- The background colors, grayscale mask or emphasis bits may have changed
	UpdateColors: (PaletteRamMask: number, IntensifyColorBits: number) -> (),
	-- Copies Count pixels of the line v points at to Position. Address is v with the span's first two tiles
	-- fetched already (they come as FirstTile and SecondTile: low plane, high plane * 256, palette offset *
	-- 65536). False, with nothing drawn, when the line cannot be cached or those tiles are not the line's.
	DrawSpan: (Target: buffer, Position: number, Count: number, Address: number, XScroll: number, Pages: { number }, PatternAddress: number, FirstTile: number, SecondTile: number, Epoch: number) -> boolean,
}

const LineCount = 512
const LinePixels = 512
const LineTileBytes = 64 * 4
-- 32 tile indices and the row's 8 attribute bytes
const RowBytes = 40
const RowVersionRange = 0x100000000
-- Keys stay exact integers below this many styles
const StyleLimit = 0x100000
const StyleKeyBytes = 16 * 4 + 4 * 4
const KnownStyleLimit = 1024
const RgbaTable = Palette.BuildRgbaTable()

const function New(Cart: Cartridge.Cart, PaletteRam: buffer, OutputRgba: boolean): BackgroundCache
	const Memory = Cart.Memory
	const ChrReadable = Cart.ChrReadable
	const ChrStart = Cart.ChrRomBase
	const ChrEnd = Cart.ChrRamBase + Cart.ChrRamSize
	const PixelBytes = if OutputRgba then 4 else 2
	const GroupBytes = PixelBytes * 4

	const Strips = buffer.create(LineCount * LinePixels * PixelBytes)
	const StripTiles = buffer.create(LineCount * LineTileBytes)
	-- Per line and nametable side (Line * 2 + Side)
	const LineKeys: { number } = table.create(LineCount * 2, -1)
	LineKeys[0] = -1
	-- Per nametable row (Line // 8 * 2 + Side)
	const RowContents = buffer.create(LineCount // 4 * RowBytes)
	const RowVersions: { number } = table.create(LineCount // 4, 0)
	RowVersions[0] = 0
	const RowEpochs: { number } = table.create(LineCount // 4, -1)
	RowEpochs[0] = -1
	local LastRowVersion = 0

	-- 4 pixels of one palette per entry: (palette offset * 64 + 4-pixel pattern byte) * GroupBytes
	const GroupColors = buffer.create(1024 * GroupBytes)
	const PairColors = buffer.create(16 * 2 * PixelBytes)
	const PaletteColors: { number } = table.create(3, 0)
	PaletteColors[0] = 0
	const PaletteKeys: { number } = table.create(4, -1)

	-- The style in use and what it was made from
	const StyleKey = buffer.create(StyleKeyBytes)
	local StyleIds: { [string]: number } = {}
	local KnownStyles = 0
	local LastStyle = 0
	local Style = 0
	local StyleCacheable = false
	local StyleColorsChanged = true
	local StylePages: { number }? = nil
	local StylePatternAddress = -1
	local StyleMapVersion = -1
	local StyleChrVersion = -1

	const function UpdateColors(PaletteRamMask: number, IntensifyColorBits: number)
		const Backdrop = buffer.readu8(PaletteRam, 0)

		for Index = 0, 3 do
			const First = buffer.readu8(PaletteRam, Index * 4 + 1)
			const Second = buffer.readu8(PaletteRam, Index * 4 + 2)
			const Third = buffer.readu8(PaletteRam, Index * 4 + 3)
			local Key = First + Second * 0x40 + Third * 0x1000 + Backdrop * 0x40000

			if OutputRgba then
				Key += (if PaletteRamMask == 0x3F then 0 else 0x1000000) + IntensifyColorBits // 0x40 * 0x2000000
			end

			if PaletteKeys[Index + 1] == Key then
				continue
			end

			PaletteKeys[Index + 1] = Key
			StyleColorsChanged = true
			buffer.writeu32(StyleKey, 64 + Index * 4, Key)
			PaletteColors[0] = Backdrop
			PaletteColors[1] = First
			PaletteColors[2] = Second
			PaletteColors[3] = Third

			for Pair = 0, 15 do
				const Left = PaletteColors[Pair // 4]
				const Right = PaletteColors[Pair % 4]

				if OutputRgba then
					buffer.writeu32(PairColors, Pair * 8, buffer.readu32(RgbaTable, (bit32.band(Left, PaletteRamMask) + IntensifyColorBits) * 4))
					buffer.writeu32(PairColors, Pair * 8 + 4, buffer.readu32(RgbaTable, (bit32.band(Right, PaletteRamMask) + IntensifyColorBits) * 4))
				else
					buffer.writeu16(PairColors, Pair * 4, Left)
					buffer.writeu16(PairColors, Pair * 4 + 2, Right)
				end
			end

			const HalfBytes = GroupBytes // 2
			local Entry = Index * 256 * GroupBytes

			for Byte = 0, 255 do
				buffer.copy(GroupColors, Entry, PairColors, Byte // 16 * HalfBytes, HalfBytes)
				buffer.copy(GroupColors, Entry + HalfBytes, PairColors, Byte % 16 * HalfBytes, HalfBytes)
				Entry += GroupBytes
			end
		end
	end

	const function UpdateStyle(Pages: { number }, PatternAddress: number)
		const FirstSlot = PatternAddress // 256

		if StyleChrVersion ~= Cart.ChrVersion or KnownStyles >= KnownStyleLimit then
			-- Old styles never come back with new CHR contents
			StyleIds = {}
			KnownStyles = 0
		end

		StylePages = Pages
		StylePatternAddress = PatternAddress
		StyleMapVersion = Cart.ChrMapVersion
		StyleChrVersion = Cart.ChrVersion
		StyleColorsChanged = false
		StyleCacheable = true

		for Slot = 0, 15 do
			const Base = Pages[FirstSlot + Slot]

			if Base >= 0 and (Base < ChrStart or Base >= ChrEnd) then
				StyleCacheable = false
			end

			buffer.writeu32(StyleKey, Slot * 4, Base + 1)
		end

		const Key = buffer.tostring(StyleKey)

		if const Known = StyleIds[Key] then
			Style = Known
		else
			LastStyle += 1

			if LastStyle == StyleLimit then
				LastStyle = 0
				StyleIds = {}

				for Index = 0, LineCount * 2 - 1 do
					LineKeys[Index] = -1
				end
			end

			StyleIds[Key] = LastStyle
			KnownStyles += 1
			Style = LastStyle
		end
	end

	const function DrawLine(Line: number, Side: number, RowOffset: number, Pages: { number }, PatternAddress: number)
		const FineY = PatternAddress + Line % 8
		-- The quadrant row (coarse Y bit 1) is in the attribute bytes' high half
		const AttributeDivisor = if Line // 16 % 2 == 0 then 1 else 16
		local Target = (Line * LinePixels + Side * 256) * PixelBytes
		local TileTarget = Line * LineTileBytes + Side * 128

		for Tile = 0, 31 do
			const TileAddress = buffer.readu8(RowContents, RowOffset + Tile) * 16 + FineY
			const Base = Pages[TileAddress // 256]
			const Attribute = buffer.readu8(RowContents, RowOffset + 32 + Tile // 4) // AttributeDivisor
			const PaletteOffset = (if Tile % 4 < 2 then Attribute % 4 else Attribute // 4 % 4) * 4
			-- The high plane is in the same 256-byte page as the low plane
			const Planes = if Base >= 0
				then buffer.readu8(Memory, Base + TileAddress % 256) + buffer.readu8(Memory, Base + TileAddress % 256 + 8) * 256
				else TileAddress % 256 + (TileAddress % 256 + 8) * 256
			const Pattern = buffer.readu16(TilePatterns, Planes * 2)

			buffer.copy(Strips, Target, GroupColors, (PaletteOffset * 64 + Pattern // 256) * GroupBytes, GroupBytes)
			buffer.copy(Strips, Target + GroupBytes, GroupColors, (PaletteOffset * 64 + Pattern % 256) * GroupBytes, GroupBytes)
			buffer.writeu32(StripTiles, TileTarget, Planes + PaletteOffset * 65536)
			Target += GroupBytes * 2
			TileTarget += 4
		end
	end

	-- Makes one nametable's part of a line current
	const function UpdateLine(Line: number, Side: number, Pages: { number }, PatternAddress: number, Epoch: number): boolean
		const Row = Line // 8 * 2 + Side
		const RowOffset = Row * RowBytes

		if RowEpochs[Row] ~= Epoch then
			const CoarseY = Line // 8 % 32
			const FirstSlot = 0x20 + (Line // 256 * 2 + Side) * 4
			const TilePage = ChrReadable[FirstSlot + CoarseY // 8]
			const AttributePage = ChrReadable[FirstSlot + 3]

			if TilePage < 0 or AttributePage < 0 then
				return false
			end

			const Tiles = TilePage + CoarseY % 8 * 32
			const Attributes = AttributePage + 0xC0 + CoarseY // 4 * 8

			if
				buffer.readu32(Memory, Tiles) ~= buffer.readu32(RowContents, RowOffset)
				or buffer.readu32(Memory, Tiles + 4) ~= buffer.readu32(RowContents, RowOffset + 4)
				or buffer.readu32(Memory, Tiles + 8) ~= buffer.readu32(RowContents, RowOffset + 8)
				or buffer.readu32(Memory, Tiles + 12) ~= buffer.readu32(RowContents, RowOffset + 12)
				or buffer.readu32(Memory, Tiles + 16) ~= buffer.readu32(RowContents, RowOffset + 16)
				or buffer.readu32(Memory, Tiles + 20) ~= buffer.readu32(RowContents, RowOffset + 20)
				or buffer.readu32(Memory, Tiles + 24) ~= buffer.readu32(RowContents, RowOffset + 24)
				or buffer.readu32(Memory, Tiles + 28) ~= buffer.readu32(RowContents, RowOffset + 28)
				or buffer.readu32(Memory, Attributes) ~= buffer.readu32(RowContents, RowOffset + 32)
				or buffer.readu32(Memory, Attributes + 4) ~= buffer.readu32(RowContents, RowOffset + 36)
			then
				buffer.copy(RowContents, RowOffset, Memory, Tiles, 32)
				buffer.copy(RowContents, RowOffset + 32, Memory, Attributes, 8)
				LastRowVersion += 1
				RowVersions[Row] = LastRowVersion
			end

			RowEpochs[Row] = Epoch
		end

		const Key = Style * RowVersionRange + RowVersions[Row]

		if LineKeys[Line * 2 + Side] ~= Key then
			LineKeys[Line * 2 + Side] = Key
			DrawLine(Line, Side, RowOffset, Pages, PatternAddress)
		end

		return true
	end

	const function DrawSpan(
		Target: buffer,
		Position: number,
		Count: number,
		Address: number,
		XScroll: number,
		Pages: { number },
		PatternAddress: number,
		FirstTile: number,
		SecondTile: number,
		Epoch: number
	): boolean
		if StyleMapVersion ~= Cart.ChrMapVersion or StyleChrVersion ~= Cart.ChrVersion or StyleColorsChanged or StylePatternAddress ~= PatternAddress or StylePages ~= Pages then
			UpdateStyle(Pages, PatternAddress)
		end

		if not StyleCacheable then
			return false
		end

		const Line = Address // 2048 % 2 * 256 + Address // 32 % 32 * 8 + Address // 4096 % 8
		-- The span starts in the tile two columns before v
		const Column = (Address % 32 + Address // 1024 % 2 * 32 + 62) % 64
		const FirstPixel = Column * 8 + XScroll
		const FirstSide = FirstPixel // 256
		const LastSide = (FirstPixel + Count - 1) // 256 % 2

		if not UpdateLine(Line, FirstSide, Pages, PatternAddress, Epoch) or (LastSide ~= FirstSide and not UpdateLine(Line, LastSide, Pages, PatternAddress, Epoch)) then
			return false
		end

		const LineTiles = Line * LineTileBytes

		if buffer.readu32(StripTiles, LineTiles + Column * 4) ~= FirstTile or buffer.readu32(StripTiles, LineTiles + (Column + 1) % 64 * 4) ~= SecondTile then
			return false
		end

		const LineStart = Line * LinePixels * PixelBytes
		const Unwrapped = LinePixels - FirstPixel

		if Count <= Unwrapped then
			buffer.copy(Target, Position * PixelBytes, Strips, LineStart + FirstPixel * PixelBytes, Count * PixelBytes)
		else
			buffer.copy(Target, Position * PixelBytes, Strips, LineStart + FirstPixel * PixelBytes, Unwrapped * PixelBytes)
			buffer.copy(Target, (Position + Unwrapped) * PixelBytes, Strips, LineStart, (Count - Unwrapped) * PixelBytes)
		end

		return true
	end

	return {
		UpdateColors = UpdateColors,
		DrawSpan = DrawSpan,
	}
end

return New
