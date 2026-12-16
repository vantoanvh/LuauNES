--!optimize 2
--!native

--[[
	2C02 PPU, a port of MesenCE's NesPpu/DefaultNesPpu with MesenCE's default settings folded in
	(no OAM decay, no optional scroll/OAM glitches, sprite limit on, input polled on scanline 241).
	It goes past MesenCE, following TriCNES, in two places: register accesses in the middle of a background
	fetch (see AddressLatch), and a full secondary OAM that stays full while rendering is off.

	Owned State
		Dot/scanline counters, VRAM address registers, background shifters, sprite evaluation and
		sprite shifter state, OAM, secondary OAM, palette RAM and two 256x240 uint16 output buffers
		(palette index in bits 0-5, emphasis in bits 6-8, as MesenCE's frame buffer).

	Design Notes
		Run(RunTo) executes every dot due by RunTo (a dot at clock M is due when M + divider <= RunTo).
		MesenCE's NesPpu::Run always executes at least one dot per call, but each of its calls advances
		RunTo by at least one divider, so that first dot is always due: running dots only when due lets the
		CPU call Run lazily (catch-up) with identical results.
		Run returns the RunTo at which the next CPU-visible event happens (NMI flag set/clear, input poll,
		frame end); the CPU must call Run again no later than that. With EverySync, it returns -inf so the
		CPU syncs on every half cycle (for mappers that watch the PPU bus).
		Grayscale/emphasis bits are applied to already drawn pixels in batches when $2001 changes and when
		the frame is sent (MesenCE's UpdateGrayscaleAndIntensifyBits).
]]

const Cartridge = require("./Cartridge")
const ForecastA12Rises = require("./A12Forecast")
const NewAddressLatch = require("./AddressLatch")
const NewBackgroundCache = require("./BackgroundCache")
const NewLineSprites = require("./LineSprites")
const Palette = require("./Palette")
const NewPpuOpenBus = require("./PpuOpenBus")
const SaveState = require("./SaveState")
const TilePatterns = require("./TilePatterns")

export type Environment = {
	Region: string,
	PpuModel: number,
	Cart: Cartridge.Cart,
	EverySync: boolean,
	-- Screen as RGBA (4 bytes per pixel) instead of MesenCE's uint16 palette indices
	OutputRgba: boolean,
	SetNmiFlag: () -> (),
	ClearNmiFlag: () -> (),
	RunDmaTransfer: (Page: number) -> (),
	PollInput: () -> (),
	FrameDone: () -> (),
	-- MesenCE's NsfPpu: dots only advance the position (no vblank, rendering or deferred register effects)
	NsfMode: boolean,
}

export type Ppu = {
	Run: (RunTo: number) -> number,
	-- What Run would return now: the next RunTo it must be called with, after the mapper or a register changed
	GetNextSync: () -> number,
	ReadRegister: (Address: number) -> number,
	WriteRegister: (Address: number, Value: number) -> (),
	-- Count writes to $2004 at once; returns false (nothing written) when evaluation or rendering uses OAM
	WriteOamRun: (Source: buffer, Offset: number, Count: number) -> boolean,
	UpdateTimings: (Region: string) -> (),
	Reset: (SoftReset: boolean) -> (),
	GetFrameCount: () -> number,
	-- The last completed frame
	GetScreenBuffer: () -> buffer,
	GetPosition: () -> (number, number),
	GetBusDotRunTo: () -> number,
	IsVerticalBlankSet: () -> boolean,
	GetFrameCycle: () -> number,
	SetDrawing: (Enabled: boolean) -> (),
	GetDotsUntilA12Rises: (Rises: number) -> number,
		-- Zapper light sensor aimed at an on-screen pixel (palette index output only)
		DetectLight: (X: number, Y: number) -> boolean,
		Serialize: (Writer: SaveState.Writer) -> (),
		Deserialize: (Reader: SaveState.Reader) -> (),
	}

-- MemoryOperationType values passed to mapper VRAM reads
const PpuRenderingRead = 0
const PpuDataRead = 1

const SpriteShifterDone = 0x8000
const MinimumDotsBetweenA12Rises = 6
const ScreenPixelCount = 256 * 240
const RgbaTable = Palette.BuildRgbaTable()

-- Palette RAM contents at power on (non-random RAM state; matches blargg's palette test)
const PaletteBootValues = { 0x09, 0x01, 0x00, 0x01, 0x00, 0x02, 0x02, 0x0D, 0x08, 0x10, 0x08, 0x24, 0x00, 0x00, 0x04, 0x2C, 0x09, 0x01, 0x34, 0x03, 0x00, 0x04, 0x00, 0x14, 0x08, 0x3A, 0x00, 0x02, 0x00, 0x20, 0x2C, 0x08 }

-- 2^(8 - fine X): divides the 16-bit background shifters down to the 8 pixels shown in a tile
const ScrollDivisors = { [0] = 256, 128, 64, 32, 16, 8, 4, 2 }

-- 4^quadrant: divides an attribute byte down to the 2 palette bits of a 16x16 quadrant
const AttributeDivisors = { [0] = 1, 4, 16, 64 }

-- 2^slot and its complement within a byte, for the 8 sprite slots' bits in the shifter masks
const SlotBits = { [0] = 1, 2, 4, 8, 16, 32, 64, 128 }
const SlotMasks = { [0] = 0xFE, 0xFD, 0xFB, 0xF7, 0xEF, 0xDF, 0xBF, 0x7F }

const ReversedBytes: { number } = table.create(256, 0)

for Value = 0, 255 do
	local Reversed = 0

	for Bit = 0, 7 do
		if bit32.btest(Value, bit32.lshift(1, Bit)) then
			Reversed = bit32.bor(Reversed, bit32.lshift(1, 7 - Bit))
		end
	end

	ReversedBytes[Value] = Reversed
end


const function NewPpu(Env: Environment): Ppu
	const Ppu = {} :: Ppu
	const Cart = Env.Cart
	const CartReadVram = Cart.ReadVram
	-- Without a custom VRAM read, CHR/nametable reads are decoded here from the cartridge page table
	const FastVramRead = Cart.Hooks.ReadVram == nil
	const CartMemory = Cart.Memory
	const ChrReadable = Cart.ChrReadable
	const CartWriteVram = Cart.WriteVram
	const VramAddressChange = Cart.VramAddressChange
	const PlainVramRead = FastVramRead and VramAddressChange == nil
	-- A mapper reading VRAM itself can still hand out the page tables for whole tile and sprite fetches
	const GetFetchPages = if VramAddressChange == nil then Cart.Hooks.GetFetchPages else nil
	const FinishFetches = Cart.Hooks.FinishFetches
	-- The bus hook only reacts to A12 changes: it is called only when A12 differs from its last call
	const HookA12Only = Cart.VramHookA12Only
	local LastHookA12 = -1
	const SetNmiFlag = Env.SetNmiFlag
	const ClearNmiFlag = Env.ClearNmiFlag
	const NsfMode = Env.NsfMode
	const IsNtsc = Env.Region == "Ntsc"
	const IsPal = Env.Region == "Pal"
	const PpuModel = Env.PpuModel
	const Is2C02 = PpuModel == 0
	const Is2C05 = PpuModel >= 6 and PpuModel <= 10

	const SpriteRam = buffer.create(0x100)
	const SecondarySpriteRam = buffer.create(0x20)
	-- The secondary OAM entry of the sprite being fetched, read a byte at a time
	const SpriteEntry = buffer.create(4)
	const LineSprites = NewLineSprites(SpriteRam)
	const LineSpriteOffsets = LineSprites.Offsets
	const AddressLatch = NewAddressLatch(Cart)
	const PaletteRam = buffer.create(0x20)
	-- Background color pairs per palette, rebuilt when palette RAM changes: offset Palette * 16 + Pair * 4
	-- holds two uint16 pixels for the 2-bit pixel pair (first pixel in the high bits of Pair)
	const PairColors = buffer.create(512)
	local PaletteVersion = 0
	local PairColorsVersion = -1
	const OutputRgba = Env.OutputRgba
	const Background = NewBackgroundCache(Cart, PaletteRam, OutputRgba)
	-- Output pixels of the 32 palette entries (entry 0 of each palette is the backdrop), for span drawing
	const PixelColors = buffer.create(32 * 4)
	local DrawColorsVersion = -1
	-- Stepped whenever VRAM or its mapping may have changed since the last drawn span
	local VramEpoch = 0
	const OutputBuffers = { buffer.create(ScreenPixelCount * (if OutputRgba then 4 else 2)), buffer.create(ScreenPixelCount * (if OutputRgba then 4 else 2)) }
	local CurrentBuffer = OutputBuffers[1]
	-- The last completed frame: not CurrentBuffer while a frame is being drawn
	local CompletedBuffer = CurrentBuffer
	local DrawPixels = true
	-- RGBA mode: the last two pixels drawn (frame position and palette value). MesenCE applies a $2001
	-- grayscale/emphasis change to pixels drawn more than 2 dots before it, so these two take the new bits.
	local TrailingPosition1 = -1
	local TrailingValue1 = 0
	local TrailingPosition2 = -1
	local TrailingValue2 = 0

	for Index = 0, 0x1F do
		buffer.writeu8(PaletteRam, Index, PaletteBootValues[Index + 1])
	end

	-- Sprite tile slots (MesenCE's NesSpriteInfo _spriteTiles[64])
	const SpriteTileLow: { number } = table.create(64, 0)

	SpriteTileLow[0] = 0

	const SpriteTileHigh: { number } = table.create(64, 0)

	SpriteTileHigh[0] = 0

	const SpriteTileX: { number } = table.create(64, 0)

	SpriteTileX[0] = 0

	const SpriteTilePalette: { number } = table.create(64, 0)

	SpriteTilePalette[0] = 0

	const SpriteTilePriority: { boolean } = table.create(64, false)

	SpriteTilePriority[0] = false

	-- Ordered by X coordinate; index 8 is a sentinel
	const SpriteShifterList: { number } = table.create(9, SpriteShifterDone)
	-- Per-pixel winning sprite of the tile being rendered (RenderVisibleDots scratch)
	const TileSpriteSlot: { number } = table.create(8, 0)
	const TileSpriteColor: { number } = table.create(8, 0)
	-- First pixel of each sprite slot in the span being drawn (RunSpanSprites scratch)
	const SpanSpriteStart: { number } = table.create(8, 0)
	SpanSpriteStart[0] = 0

	SpriteShifterList[0] = SpriteShifterDone

	local MasterClock = 0
	local MasterClockDivider = 4
	local Cycle = 0
	local Scanline = 0
	local FrameCount = 0
	local NmiScanline = 241
	local VblankEnd = 260
	local PalSpriteEvalScanline = NmiScanline + 24
	const EventPositions: { number } = {}
	-- Dots executed by the current Run (including the one executing) and the clock of its first dot; mapper
	-- hooks use them to place a bus change in time (GetBusDotRunTo)
	local CurrentDot = 0
	local RunDotCount = 0
	local RunBaseClock = 0
	const MapperDotsUntilIrq = Cart.Hooks.GetDotsUntilIrq

	local VideoRamAddress = 0
	local TmpVideoRamAddress = 0
	local XScroll = 0
	local WriteToggle = false
	local HighBitShift = 0
	local LowBitShift = 0
	local SpriteRamAddress = 0
	const OpenBus = NewPpuOpenBus()
	local PpuBusAddress = 0
	local MemoryReadBuffer = 0

	-- PPUCTRL
	local VerticalWrite = false
	local SpritePatternAddress = 0
	local BackgroundPatternAddress = 0
	local LargeSprites = false
	local NmiOnVerticalBlank = false

	-- PPUMASK
	local Grayscale = false
	local BackgroundMask = false
	local SpriteMask = false
	local BackgroundEnabled = false
	local SpritesEnabled = false
	local IntensifyRed = false
	local IntensifyGreen = false
	local IntensifyBlue = false

	-- PPUSTATUS
	local SpriteOverflow = false
	local Sprite0Hit = false
	local VerticalBlank = false

	local RenderingEnabled = false
	local PrevRenderingEnabled = false
	local NeedStateUpdate = false
	local PreventVblFlag = false
	local MinimumDrawBgCycle = 0
	local MinimumDrawSpriteCycle = 0
	local MinimumDrawSpriteStandardCycle = 0
	local PaletteRamMask = 0x3F
	local IntensifyColorBits = 0
	local LastUpdatedPixel = -1

	-- Background tile being fetched
	local TileAddress = 0
	local TileLow = 0
	local TileHigh = 0
	local TilePaletteOffset = 0
	local CurrentTilePalette = 0
	local PreviousTilePalette = 0

	-- Sprite evaluation
	local Sprite0Visible = false
	local Sprite0Added = false
	local SpriteCount = 0
	local SpriteIndex = 0
	-- 0x20 when secondary OAM is full: the address then stays, reading entry 0, until a rendering line resets
	-- it at dots 64, 256 and 340
	local SecondaryOamAddress = 0
	local OamCopyBuffer = 0
	local SpriteInRange = false
	local OamCopyDone = false
	local OverflowBugCounter = 0
	-- How many secondary OAM entries can hold a sprite of line EvaluatedScanline (for the sprite size
	-- EvaluatedLarge); on another line, all can
	local EvaluatedSprites = 8
	local EvaluatedScanline = -1
	local EvaluatedLarge = false

	-- Sprite shifters
	-- Shifter slots from this one on are empty
	local LoadedSprites = 8
	local NextSpriteShifter = 0
	local NextSpriteShifterCycle = 0
	local ActiveSpriteShifters = 0
	local CountingSpriteShifters = 0
	local ExpiredSpriteShifters = 0
	local DotSkipped = 0
	local ProcessSprites = false

	-- Delayed $2006/$2007 effects
	local UpdateVramAddressDelay = 0
	local UpdateVramAddress = 0
	local IgnoreVramRead = 0
	local NeedVideoRamIncrement = false
	local DataReadStateMachine = 0
	local DataWriteStateMachine = 0
	local DataWriteLatch = 0

	const function SetBusAddress(Address: number)
		PpuBusAddress = Address

		if VramAddressChange and (not HookA12Only or bit32.band(Address, 0x1000) ~= LastHookA12) then
			LastHookA12 = bit32.band(Address, 0x1000)
			VramAddressChange(Address)
		end
	end

	const function ReadVram(Address: number, OperationType: number): number
		PpuBusAddress = Address

		if VramAddressChange and (not HookA12Only or bit32.band(Address, 0x1000) ~= LastHookA12) then
			LastHookA12 = bit32.band(Address, 0x1000)
			VramAddressChange(Address)
		end

		if FastVramRead then
			const Base = ChrReadable[Address // 256]

			if Base >= 0 then
				return buffer.readu8(CartMemory, Base + Address % 0x100)
			end
			-- Open bus: the low byte of the address
			return Address % 0x100
		end

		return CartReadVram(Address, OperationType)
	end

	const function UpdateMinimumDrawCycles()
		MinimumDrawBgCycle = if BackgroundEnabled then (if BackgroundMask then 0 else 8) else 300
		MinimumDrawSpriteCycle = if SpritesEnabled then (if SpriteMask then 0 else 8) else 300
		MinimumDrawSpriteStandardCycle = MinimumDrawSpriteCycle
	end

	const function UpdateColorBitMasks()
		PaletteRamMask = if Grayscale then 0x30 else 0x3F
		IntensifyColorBits = bit32.bor(if IntensifyRed then 0x40 else 0, if IntensifyGreen then 0x80 else 0, if IntensifyBlue then 0x100 else 0)
		PaletteVersion += 1
	end

	-- Writes a pixel: its palette value, or in RGBA mode its color under the current grayscale/emphasis bits
	const function StorePixel(Position: number, Value: number)
		if not DrawPixels then
			return
		end
		if OutputRgba then
			buffer.writeu32(CurrentBuffer, Position * 4, buffer.readu32(RgbaTable, (bit32.band(Value, PaletteRamMask) + IntensifyColorBits) * 4))
			TrailingPosition1 = TrailingPosition2
			TrailingValue1 = TrailingValue2
			TrailingPosition2 = Position
			TrailingValue2 = Value
		else
			buffer.writeu16(CurrentBuffer, Position * 2, Value)
		end
	end

	-- Draws Count pixels of one palette value
	const function FillPixels(Position: number, Count: number, Value: number)
		const PixelBytes = if OutputRgba then 4 else 2
		const Start = Position * PixelBytes
		const Size = Count * PixelBytes
		local Filled = PixelBytes

		if OutputRgba then
			buffer.writeu32(CurrentBuffer, Start, buffer.readu32(RgbaTable, (bit32.band(Value, PaletteRamMask) + IntensifyColorBits) * 4))
		else
			buffer.writeu16(CurrentBuffer, Start, Value)
		end

		while Filled < Size do
			const Copied = math.min(Filled, Size - Filled)

			buffer.copy(CurrentBuffer, Start + Filled, CurrentBuffer, Start, Copied)
			Filled += Copied
		end
	end

	-- Applies the current grayscale/emphasis bits to the pixels drawn since the last update
	const function UpdateGrayscaleAndIntensifyBits()
		if Scanline < 0 or Scanline > NmiScanline then
			UpdateColorBitMasks()

			return
		end

		local PixelNumber: number

		if Scanline >= 240 then
			PixelNumber = 61439
		elseif Cycle < 3 then
			PixelNumber = bit32.lshift(Scanline, 8) - 1
		elseif Cycle <= 258 then
			PixelNumber = bit32.lshift(Scanline, 8) + Cycle - 3
		else
			PixelNumber = bit32.lshift(Scanline, 8) + 255
		end

		if OutputRgba then
			-- Pixels are stored with the bits active when drawn; the ones drawn after PixelNumber take the new bits
			UpdateColorBitMasks()

			if TrailingPosition1 > PixelNumber and DrawPixels then
				buffer.writeu32(CurrentBuffer, TrailingPosition1 * 4, buffer.readu32(RgbaTable, (bit32.band(TrailingValue1, PaletteRamMask) + IntensifyColorBits) * 4))
			end

			if TrailingPosition2 > PixelNumber and DrawPixels then
				buffer.writeu32(CurrentBuffer, TrailingPosition2 * 4, buffer.readu32(RgbaTable, (bit32.band(TrailingValue2, PaletteRamMask) + IntensifyColorBits) * 4))
			end

			return
		end

		if PaletteRamMask == 0x3F and IntensifyColorBits == 0 then
			UpdateColorBitMasks()
			LastUpdatedPixel = PixelNumber

			return
		end

		if LastUpdatedPixel < PixelNumber then
			if DrawPixels then
				for Pixel = LastUpdatedPixel + 1, PixelNumber do
					const Offset = Pixel * 2

					buffer.writeu16(CurrentBuffer, Offset, bit32.bor(bit32.band(buffer.readu16(CurrentBuffer, Offset), PaletteRamMask), IntensifyColorBits))
				end
			end

			LastUpdatedPixel = PixelNumber
		end

		UpdateColorBitMasks()
	end

	const function ReadPaletteRam(Address: number): number
		local Index = Address % 0x20

		if Index == 0x10 or Index == 0x14 or Index == 0x18 or Index == 0x1C then
			Index %= 0x10
		end

		return buffer.readu8(PaletteRam, Index)
	end

	const function WritePaletteRam(Address: number, Value: number)
		const Index = Address % 0x20
		const Color = Value % 0x40

		PaletteVersion += 1

		if Index % 0x4 == 0 then
			-- $3F00/$3F04/$3F08/$3F0C mirror $3F10/$3F14/$3F18/$3F1C
			buffer.writeu8(PaletteRam, Index % 0x10, Color)
			buffer.writeu8(PaletteRam, bit32.bor(Index % 0x10, 0x10), Color)
		else
			buffer.writeu8(PaletteRam, Index, Color)
		end
	end

	const function IncHorizontalScrolling()
		if VideoRamAddress % 0x20 == 31 then
			VideoRamAddress = bit32.bxor(bit32.band(VideoRamAddress, 0xFFE0), 0x0400)
		else
			VideoRamAddress += 1
		end
	end

	const function IncVerticalScrolling()
		local Address = VideoRamAddress

		if bit32.band(Address, 0x7000) ~= 0x7000 then
			Address += 0x1000
		else
			Address = bit32.band(Address, 0x8FFF)

			local CoarseY = bit32.rshift(bit32.band(Address, 0x03E0), 5)

			if CoarseY == 29 then
				CoarseY = 0
				Address = bit32.bxor(Address, 0x0800)
			elseif CoarseY == 31 then
				CoarseY = 0
			else
				CoarseY += 1
			end

			Address = bit32.bor(bit32.band(Address, 0xFC1F), bit32.lshift(CoarseY, 5))
		end

		VideoRamAddress = Address
	end

	const function UpdateVideoRamAddress()
		if Scanline >= 240 or not RenderingEnabled then
			VideoRamAddress = (VideoRamAddress + (if VerticalWrite then 32 else 1)) % 0x8000
			-- $2007 accesses put the new address on the bus (clocks the MMC3 IRQ counter)
			SetBusAddress(VideoRamAddress % 0x4000)
		else
			-- During rendering, $2007 accesses trigger a coarse X and a Y increment
			IncHorizontalScrolling()
			IncVerticalScrolling()
		end
	end

	const function CorruptOamRow(SourceRow: number, DestinationRow: number)
		if SourceRow ~= DestinationRow and not IsPal then
			buffer.copy(SpriteRam, bit32.lshift(DestinationRow, 3), SpriteRam, bit32.lshift(SourceRow, 3), 8)
			buffer.writeu8(SecondarySpriteRam, DestinationRow, buffer.readu8(SecondarySpriteRam, SourceRow))
			LineSprites.Invalidate()
			EvaluatedSprites = 8
		end
	end

	const function UpdateProcessSpritesFlag()
		ProcessSprites = SpriteCount > 0 or ActiveSpriteShifters ~= 0 or DotSkipped ~= 0
	end

	-- Dots 1-4 (Step 0-3) of a sprite's 8 fetch dots each read a byte of its secondary OAM entry; every dot
	-- after 257 first steps the address
	const function ReadSpriteEntry(Step: number)
		if Step < 4 then
			if Cycle ~= 257 then
				SecondaryOamAddress = math.min(SecondaryOamAddress + 1, 0x20)
			end

			buffer.writeu8(SpriteEntry, Step, buffer.readu8(SecondarySpriteRam, SecondaryOamAddress % 0x20))
		end
	end

	-- The start of a line: a full secondary OAM stays full when rendering was off at dot 339
	const function ResetPartialOamAddress()
		if SecondaryOamAddress < 0x20 then
			SecondaryOamAddress = 0
		end
	end

	const function LoadTileInfo()
		const Step = Cycle % 0x8

		if Step == 0 then
			-- Last dot of the 8-dot sequence: reload the low 8 bits of the background shifters
			HighBitShift = HighBitShift - HighBitShift % 256 + TileHigh
			LowBitShift = LowBitShift - LowBitShift % 256 + TileLow
			PreviousTilePalette = CurrentTilePalette
			CurrentTilePalette = TilePaletteOffset
		elseif Step == 1 then
			const TileIndex = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

			TileAddress = TileIndex * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
		elseif Step == 3 then
			const AttributeDivisor = AttributeDivisors[VideoRamAddress // 64 % 2 * 2 + VideoRamAddress // 2 % 2]
			const AttributeAddress = 0x23C0 + (VideoRamAddress % 0x1000 - VideoRamAddress % 0x400) + VideoRamAddress // 128 % 8 * 8 + VideoRamAddress // 4 % 8

			TilePaletteOffset = ReadVram(AttributeAddress, PpuRenderingRead) // AttributeDivisor % 4 * 4
		elseif Step == 5 then
			TileLow = ReadVram(TileAddress, PpuRenderingRead)
		elseif Step == 7 then
			TileHigh = ReadVram(TileAddress + 8, PpuRenderingRead)
		end
	end

	-- The pattern address of the sprite's row on this line, and whether the sprite is on this line
	const function GetSpriteTileAddress(SpriteY: number, TileIndex: number, Attributes: number): (number, boolean)
		const SpriteSizeMask = if LargeSprites then 15 else 7
		-- The pre-render line uses the 8-bit truncation of its hardware scanline number
		const Scanline8Bit = if Scanline >= 0 then Scanline elseif IsNtsc then 261 else 311
		local RangeResult = (Scanline8Bit % 0x100 - SpriteY) % 0x10000

		-- Vertical mirroring
		if Attributes >= 0x80 then
			RangeResult = bit32.bxor(RangeResult, SpriteSizeMask)
		end

		if LargeSprites then
			return TileIndex % 2 * 0x1000 + (TileIndex - TileIndex % 2) * 16 + (RangeResult % 16 - RangeResult % 8) * 2 + RangeResult % 8, RangeResult <= SpriteSizeMask
		end

		return SpritePatternAddress + TileIndex * 16 + RangeResult % 8, RangeResult <= SpriteSizeMask
	end

	-- Loads sprite Slot of secondary OAM into its shifter; with Pages the pattern reads are plain
	const function LoadSprite(Slot: number, Entry: number, Pages: { number }?)
		const Attributes = Entry // 0x10000 % 0x100
		const SpriteX = Entry // 0x1000000
		const SpriteTileAddress, IsInRange = GetSpriteTileAddress(Entry % 0x100, Entry // 0x100 % 0x100, Attributes)
		local Low: number
		local High: number

		if Pages then
			const Base = Pages[SpriteTileAddress // 256]
			const Offset = SpriteTileAddress % 256

			Low = if Base >= 0 then buffer.readu8(CartMemory, Base + Offset) else Offset
			High = if Base >= 0 then buffer.readu8(CartMemory, Base + Offset + 8) else Offset + 8
		else
			Low = ReadVram(SpriteTileAddress, PpuRenderingRead)
			High = ReadVram(SpriteTileAddress + 8, PpuRenderingRead)
		end

		SpriteTilePriority[Slot] = bit32.btest(Attributes, 0x20)
		SpriteTilePalette[Slot] = Attributes % 4 * 4 + 0x10
		SpriteTileX[Slot] = SpriteX

		if IsInRange then
			if bit32.btest(Attributes, 0x40) then
				Low = ReversedBytes[Low]
				High = ReversedBytes[High]
			end

			SpriteTileLow[Slot] = Low
			SpriteTileHigh[Slot] = High
			SpriteShifterList[Slot] = (SpriteX + 1) * 16 + Slot
			-- Clear the expired flag: the counter was reloaded
			ExpiredSpriteShifters = bit32.band(ExpiredSpriteShifters, SlotMasks[Slot])
			SpriteCount += 1
			ProcessSprites = true
		else
			SpriteTileLow[Slot] = 0
			SpriteTileHigh[Slot] = 0
			SpriteShifterList[Slot] = SpriteShifterDone
		end

		SpriteIndex = Slot + 1
		LoadedSprites = math.max(LoadedSprites, SpriteIndex)
	end

	const function ShiftTileRegisters()
		LowBitShift = LowBitShift * 2 % 0x10000
		-- The high shifter fills with 1s
		HighBitShift = HighBitShift * 2 % 0x10000 + 1
	end

	const function GetPixelColor(): number
		const Offset = XScroll
		local BackgroundColor = 0
		local SpriteBgColor = 0

		if Cycle > MinimumDrawBgCycle then
			-- Bit 15 - fine X of the shifters
			const Divisor = ScrollDivisors[Offset] * 128

			SpriteBgColor = LowBitShift // Divisor % 2 + HighBitShift // Divisor % 2 * 2
			BackgroundColor = SpriteBgColor
		end

		if ProcessSprites and PrevRenderingEnabled then
			local SpriteSlot = -1
			local SpriteColor = 0

			-- Output and shift every active shifter, lowest priority first so higher priorities override
			local Remaining = if DotSkipped ~= 0 then 0xFF else ActiveSpriteShifters

			while Remaining ~= 0 do
				const Slot = 31 - bit32.countlz(Remaining)

				Remaining -= SlotBits[Slot]

				const Low = SpriteTileLow[Slot]
				const High = SpriteTileHigh[Slot]
				const Color = High // 128 * 2 + Low // 128

				if Color ~= 0 then
					SpriteSlot = Slot
					SpriteColor = Color
				end

				const ShiftedLow = Low * 2 % 256
				const ShiftedHigh = High * 2 % 256

				SpriteTileLow[Slot] = ShiftedLow
				SpriteTileHigh[Slot] = ShiftedHigh

				if ShiftedLow + ShiftedHigh == 0 then
					ActiveSpriteShifters = bit32.band(ActiveSpriteShifters, SlotMasks[Slot])
					UpdateProcessSpritesFlag()
				end
			end

			if Cycle > MinimumDrawSpriteCycle and SpritesEnabled and SpriteColor ~= 0 then
				-- Sprite 0 hit: sprite 0 and background both opaque, both layers enabled, not at x=255
				if Sprite0Visible and SpriteSlot == 0 and SpriteBgColor ~= 0 and Cycle ~= 256 and BackgroundEnabled and not Sprite0Hit and Cycle > MinimumDrawSpriteStandardCycle then
					Sprite0Hit = true
				end

				if BackgroundColor == 0 or not SpriteTilePriority[SpriteSlot] then
					return SpriteTilePalette[SpriteSlot] + SpriteColor
				end
			end
		end

		return (if Offset + (Cycle - 1) % 0x8 < 8 then PreviousTilePalette else CurrentTilePalette) + BackgroundColor
	end

	const function DrawPixel()
		const Position = bit32.lshift(Scanline, 8) + Cycle - 1

		if RenderingEnabled or bit32.band(VideoRamAddress, 0x3F00) ~= 0x3F00 then
			const Color = GetPixelColor()

			StorePixel(Position, buffer.readu8(PaletteRam, if bit32.btest(Color, 0x03) then Color else 0))
		else
			-- During forced blanking with v in $3F00-$3FFF, the palette entry at v is shown
			StorePixel(Position, buffer.readu8(PaletteRam, VideoRamAddress % 0x20))
		end
	end

	const function ProcessSpriteShifters()
		if NextSpriteShifterCycle == Cycle then
			while SpriteShifterList[NextSpriteShifter] // 16 == Cycle do
				const Bit = SlotBits[SpriteShifterList[NextSpriteShifter] % 8]

				if bit32.btest(CountingSpriteShifters, Bit) then
					-- Counting is done: switch the shifter to shift mode and mark it expired
					ActiveSpriteShifters = bit32.bor(ActiveSpriteShifters, Bit)
					ExpiredSpriteShifters = bit32.bor(ExpiredSpriteShifters, Bit)
					CountingSpriteShifters = bit32.band(CountingSpriteShifters, bit32.bnot(Bit))
				end

				NextSpriteShifter += 1
			end

			NextSpriteShifterCycle = SpriteShifterList[NextSpriteShifter] // 16
		end
	end

	-- A whole line of sprite evaluation from OAM address 0 with fewer than 8 sprites on the line: an
	-- out-of-range sprite takes 2 dots from dot 65 on, the others 8, so the scan always ends on the line
	const function EvaluateLine(Count: number)
		buffer.fill(SecondarySpriteRam, 0, 0xFF)

		for Index = 0, Count - 1 do
			buffer.writeu32(SecondarySpriteRam, Index * 4, buffer.readu32(SpriteRam, buffer.readu8(LineSpriteOffsets, Scanline * 8 + Index)))
		end

		Sprite0Added = Count > 0 and buffer.readu8(LineSpriteOffsets, Scanline * 8) == 0

		-- The Y coordinate of every out-of-range sprite is written to the next free entry: the last one stays
		if Count == 0 or buffer.readu8(LineSpriteOffsets, Scanline * 8 + Count - 1) ~= 252 then
			buffer.writeu8(SecondarySpriteRam, Count * 4, buffer.readu8(SpriteRam, 252))
		end

		SecondaryOamAddress = Count * 4
		OamCopyBuffer = buffer.readu8(SecondarySpriteRam, Count * 4)
		-- The address stepped once per even dot after the scan ended
		SpriteRamAddress = (32 - Count * 3) * 4
		SpriteInRange = false
		OverflowBugCounter = 0
		OamCopyDone = true
		EvaluatedSprites = Count
		EvaluatedScanline = Scanline
		EvaluatedLarge = LargeSprites
	end

	-- Sprite evaluation (MesenCE's ProcessSpriteEvaluation) for dots First..Last of a visible rendering line.
	-- It shares no state with pixel output or background fetches, so a run of dots is evaluated in one pass.
	const function EvaluateSprites(First: number, Last: number)
		if First == 1 and Last == 256 and SpriteRamAddress == 0 and SecondaryOamAddress == 0 then
			const Count = LineSprites.GetCount(Scanline, LargeSprites)

			if Count < 8 then
				EvaluateLine(Count)

				return
			end
		end

		EvaluatedSprites = 8

		local Dot = First

		-- Cycles 1-64 clear secondary OAM: every dot writes $FF at the address, even dots step it until it is
		-- full, so the addresses written run from the current one to the last before the final step
		if Dot < 65 then
			const ClearLast = math.min(Last, 64)
			const EvenDots = ClearLast // 2 - (Dot - 1) // 2
			const LastWritten = math.min(SecondaryOamAddress + EvenDots - 1 + ClearLast % 2, 0x20)

			for Address = SecondaryOamAddress, LastWritten do
				buffer.writeu8(SecondarySpriteRam, Address % 0x20, 0xFF)
			end

			OamCopyBuffer = 0xFF
			SecondaryOamAddress = if ClearLast == 64 then 0 else math.min(SecondaryOamAddress + EvenDots, 0x20)
			Dot = ClearLast + 1
		end

		const SpriteHeight = if LargeSprites then 16 else 8

		while Dot <= Last do
			if OamCopyDone and Dot > 65 then
				-- Evaluation is over until the next line: even dots step the high address bits and read
				-- secondary OAM, odd dots read primary OAM
				const EvenDots = Last // 2 - (Dot - 1) // 2
				const SpriteAddressHigh = (bit32.rshift(SpriteRamAddress, 2) + EvenDots) % 0x40

				SpriteRamAddress = bit32.bor(SpriteRamAddress % 0x4, bit32.lshift(SpriteAddressHigh, 2))

				if bit32.btest(Last, 1) then
					OamCopyBuffer = buffer.readu8(SpriteRam, SpriteRamAddress)
				else
					OamCopyBuffer = buffer.readu8(SecondarySpriteRam, SecondaryOamAddress % 0x20)
				end

				return
			end

			if bit32.btest(Dot, 0x01) then
				if Dot == 65 then
					Sprite0Added = false
					SpriteInRange = false
					OverflowBugCounter = 0
					OamCopyDone = false
				end
				-- Fast scan over aligned out-of-range sprites, two dots each: the odd dot reads the Y
				-- coordinate, the even dot copies it to secondary OAM and steps to the next sprite
				if Dot > 65 and not SpriteInRange and SecondaryOamAddress < 0x20 and SpriteRamAddress % 0x4 == 0 then
					while Dot < Last do
						const SpriteY = buffer.readu8(SpriteRam, SpriteRamAddress)

						if Scanline >= SpriteY and Scanline < SpriteY + SpriteHeight then
							break
						end

						OamCopyBuffer = SpriteY
						buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress, SpriteY)
						SpriteRamAddress = bit32.band(SpriteRamAddress + 4, 0xFC)
						Dot += 2

						if SpriteRamAddress == 0 then
							OamCopyDone = true

							break
						end
					end

					if OamCopyDone or Dot > Last then
						continue
					end
				end

				-- Odd cycles read primary OAM
				OamCopyBuffer = buffer.readu8(SpriteRam, SpriteRamAddress)
				Dot += 1

				continue
			end

			-- An aligned sprite found in range with room left: its 4 bytes are copied over this dot and the
			-- next 6 (even dots write, odd dots read the next byte), then the address steps to the next sprite
			if not SpriteInRange and Dot ~= 66 and Dot + 7 <= Last and SecondaryOamAddress < 0x20 and SecondaryOamAddress % 4 == 0 and SpriteRamAddress % 4 == 0 and Scanline >= OamCopyBuffer and Scanline < OamCopyBuffer + SpriteHeight then
				const Base = SpriteRamAddress
				buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress, OamCopyBuffer)
				buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress + 1, buffer.readu8(SpriteRam, Base + 1))
				buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress + 2, buffer.readu8(SpriteRam, Base + 2))
				OamCopyBuffer = buffer.readu8(SpriteRam, Base + 3)
				buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress + 3, OamCopyBuffer)
				SecondaryOamAddress += 4
				SpriteRamAddress = (Base + 4) % 0x100
				if SpriteRamAddress == 0 then
					OamCopyDone = true
				end
				Dot += 7
				continue
			end

			local SpriteAddressHigh = bit32.rshift(SpriteRamAddress, 2)
			local SpriteAddressLow = SpriteRamAddress % 0x4

			if not SpriteInRange and Scanline >= OamCopyBuffer and Scanline < OamCopyBuffer + SpriteHeight then
				SpriteInRange = true
			end

			if SecondaryOamAddress < 0x20 then
				buffer.writeu8(SecondarySpriteRam, SecondaryOamAddress, OamCopyBuffer)

				if SpriteInRange then
					if Dot == 66 then
						-- The first Y coordinate read is in range: flag "sprite 0", whichever sprite it is
						Sprite0Added = true
					end

					SpriteAddressLow += 1
					SecondaryOamAddress += 1

					if SpriteAddressLow >= 4 then
						SpriteAddressHigh = (SpriteAddressHigh + 1) % 0x40
						SpriteAddressLow = 0

						if SpriteAddressHigh == 0 then
							OamCopyDone = true
						end
					end

					-- Uses the OAM2 address (not SpriteAddressLow) to match oam_flicker_test_reenable
					if SecondaryOamAddress % 0x4 == 0 then
						SpriteInRange = false

						if SpriteAddressLow ~= 0 then
							-- Resync to the next entry unless the last copied byte, read as a Y coordinate, is in range
							if not (Scanline >= OamCopyBuffer and Scanline < OamCopyBuffer + SpriteHeight) then
								SpriteAddressLow = 0
							end
						end
					end
				else
					SpriteAddressHigh = (SpriteAddressHigh + 1) % 0x40
					SpriteAddressLow = 0

					if SpriteAddressHigh == 0 then
						OamCopyDone = true
					end
				end
			else
				OamCopyBuffer = buffer.readu8(SecondarySpriteRam, SecondaryOamAddress % 0x20)

				-- 8 sprites found: check the next sprites for overflow, with the hardware evaluation bug
				if SpriteInRange then
					SpriteOverflow = true
					SpriteAddressLow += 1

					if SpriteAddressLow == 4 then
						SpriteAddressHigh = (SpriteAddressHigh + 1) % 0x40
						SpriteAddressLow = 0
					end

					if OverflowBugCounter == 0 then
						OverflowBugCounter = 3
					elseif OverflowBugCounter > 0 then
						OverflowBugCounter -= 1

						if OverflowBugCounter == 0 then
							OamCopyDone = true
							SpriteAddressLow = 0
						end
					end
				else
					-- Sprite not on this scanline: increment both H and L (hardware bug)
					SpriteAddressHigh = (SpriteAddressHigh + 1) % 0x40
					SpriteAddressLow = (SpriteAddressLow + 1) % 0x4

					if SpriteAddressHigh == 0 then
						OamCopyDone = true
					end
				end
			end

			SpriteRamAddress = bit32.bor(SpriteAddressLow % 0x4, bit32.lshift(SpriteAddressHigh, 2))
			Dot += 1
		end
	end

	const function ProcessScanline()
		if Cycle <= 256 then
			if PrevRenderingEnabled then
				if Scanline >= 0 then
					ProcessSpriteShifters()
					DrawPixel()
					EvaluateSprites(Cycle, Cycle)
					ShiftTileRegisters()
				elseif Cycle == 1 then
					-- Pre-render line
					VerticalBlank = false
					ClearNmiFlag()
				end

				if Cycle % 0x8 == 0 then
					IncHorizontalScrolling()

					if Cycle == 256 then
						IncVerticalScrolling()
						SecondaryOamAddress = 0
					end
				end

				LoadTileInfo()
			elseif Scanline >= 0 then
				ProcessSpriteShifters()
				DrawPixel()
			elseif Cycle == 1 then
				VerticalBlank = false
				ClearNmiFlag()
			end
		elseif Cycle <= 320 then
			if PrevRenderingEnabled then
				Sprite0Visible = Sprite0Added
				-- OAMADDR is set to 0 during ticks 257-320 of the pre-render and visible lines
				SpriteRamAddress = 0

				const Step = (Cycle - 257) % 8

				if Step == 0 or Step == 2 then
					-- Garbage nametable fetches (needed for MC-ACC IRQs)
					ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)
				elseif Step == 4 then
					LoadSprite((Cycle - 257) // 8, buffer.readu32(SpriteEntry, 0), nil)
				end

				if Scanline == -1 and Cycle >= 280 and Cycle <= 304 then
					-- Copy vertical scrolling from t
					VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0x841F), bit32.band(TmpVideoRamAddress, 0x7BE0))
				end

				ReadSpriteEntry(Step)
			end

			if Cycle == 257 then
				SpriteIndex = 0
				SpriteCount = 0

				if PrevRenderingEnabled then
					-- Copy horizontal scrolling from t
					VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0xFBE0), bit32.band(TmpVideoRamAddress, 0x041F))
				end
			end
		elseif Cycle <= 336 then
			if PrevRenderingEnabled then
				if Cycle == 321 then
					SecondaryOamAddress = math.min(SecondaryOamAddress + 1, 0x20)
				elseif Cycle == 328 or Cycle == 336 then
					IncHorizontalScrolling()
				end

				ShiftTileRegisters()
				LoadTileInfo()
			end
		elseif Cycle == 337 then
			if RenderingEnabled then
				TileAddress = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)
			end
		elseif Cycle == 339 then
			ActiveSpriteShifters = 0

			if RenderingEnabled then
				TileAddress = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)
				SecondaryOamAddress = 0

				-- Put the loaded sprite shifters in count mode (unless they already finished counting)
				for Index = 0, 7 do
					const Bit = SlotBits[SpriteShifterList[Index] % 8]

					if SpriteShifterList[Index] ~= SpriteShifterDone and not bit32.btest(ExpiredSpriteShifters, Bit) then
						CountingSpriteShifters = bit32.bor(CountingSpriteShifters, Bit)
					end
				end

				if Scanline == -1 and bit32.btest(FrameCount, 0x01) and IsNtsc and Is2C02 then
					-- Odd NTSC frames with rendering enabled skip the last dot of the pre-render line
					Cycle = 340
					DotSkipped = 3
					NeedStateUpdate = true
					-- Delay all sprites by 1 pixel
					for Index = 0, 7 do
						SpriteShifterList[Index] += 16
					end

					NextSpriteShifterCycle += 1
				end
			end

			for Index = 0, 7 do
				-- Shifters not in count mode output from X=0 on the next line
				if SpriteShifterList[Index] ~= SpriteShifterDone then
					const Bit = SlotBits[SpriteShifterList[Index] % 8]

					if not bit32.btest(CountingSpriteShifters, Bit) then
						ActiveSpriteShifters = bit32.bor(ActiveSpriteShifters, Bit)
					end
				end
			end

			UpdateProcessSpritesFlag()
		end
	end

	const function SendFrame()
		UpdateGrayscaleAndIntensifyBits()
		CompletedBuffer = CurrentBuffer
		Env.FrameDone()
	end

	-- Dot 0 of each scanline
	const function ProcessScanlineFirstCycle()
		Cycle = 0
		Scanline += 1

		if Scanline > VblankEnd then
			LastUpdatedPixel = -1
			Scanline = -1
			-- Pre-render sprite fetches load the dummy $FF tiles
			SpriteCount = 0
			UpdateMinimumDrawCycles()
		end

		if Scanline == 241 then
			Env.PollInput()
		end

		if Scanline < 240 then
			-- Sort the 8 shifters by X (index 8 stays the sentinel)
			for Index = 1, LoadedSprites - 1 do
				const Value = SpriteShifterList[Index]
				local Position = Index - 1

				while Position >= 0 and SpriteShifterList[Position] > Value do
					SpriteShifterList[Position + 1] = SpriteShifterList[Position]
					Position -= 1
				end

				SpriteShifterList[Position + 1] = Value
			end

			NextSpriteShifter = 0
			NextSpriteShifterCycle = SpriteShifterList[0] // 16

			if Scanline == -1 then
				SpriteOverflow = false
				Sprite0Hit = false

				-- 2C02E+ OAM corruption when the row changes at the start of pre-render
				if RenderingEnabled then
					CorruptOamRow(bit32.rshift(SpriteRamAddress, 3), SecondaryOamAddress % 0x20)
				end

				CurrentBuffer = if CurrentBuffer == OutputBuffers[1] then OutputBuffers[2] else OutputBuffers[1]
				TrailingPosition1 = -1
				TrailingPosition2 = -1
			elseif PrevRenderingEnabled then
				ResetPartialOamAddress()

				if Scanline > 0 or not bit32.btest(FrameCount, 0x01) or not IsNtsc or not Is2C02 then
					-- Bus address from the unused nametable fetches (skipped after a skipped dot)
					SetBusAddress(bit32.bor(bit32.lshift(TileAddress, 4), bit32.rshift(VideoRamAddress, 12), BackgroundPatternAddress))
				end
			end
		elseif Scanline == 240 then
			if PrevRenderingEnabled then
				ResetPartialOamAddress()
			end
			-- At the start of vblank, the bus address goes back to v
			SetBusAddress(VideoRamAddress % 0x4000)
			SendFrame()
			FrameCount += 1
		end
	end

	-- Whether AddressLatch's effects apply to the current dot. Boards that answer reads themselves count the
	-- fetches, so theirs are not redone.
	const function IsFetchingTile(): boolean
		return FastVramRead and Scanline < 240 and RenderingEnabled and PrevRenderingEnabled and (Cycle <= 256 or (Cycle > 320 and Cycle <= 336))
	end

	const function GetPaletteOffset(Attribute: number): number
		return Attribute // AttributeDivisors[VideoRamAddress // 64 % 2 * 2 + VideoRamAddress // 2 % 2] % 4 * 4
	end

	-- v changed from PreviousAddress after the current dot: the nametable or attribute fetch on its way reads a
	-- mixed address, and the pattern fetches not yet begun use the new row
	const function FinishFetchAtNewAddress(PreviousAddress: number)
		const Step = Cycle % 8

		if Step == 1 then
			const TileIndex, Address = AddressLatch.ReadAtNewAddress(Step, PreviousAddress, VideoRamAddress)

			PpuBusAddress = Address
			TileAddress = TileIndex * 16 + BackgroundPatternAddress
		elseif Step == 3 then
			const Attribute, Address = AddressLatch.ReadAtNewAddress(Step, PreviousAddress, VideoRamAddress)

			PpuBusAddress = Address
			TilePaletteOffset = GetPaletteOffset(Attribute)
		end

		if Step >= 1 and Step <= 6 then
			TileAddress += VideoRamAddress // 4096 - TileAddress % 8
		end
	end

	-- $2007 reads on the first dot of the current fetch
	const function FetchThroughOpenLatch(): number
		const Step = Cycle % 8
		local LastByte = TileHigh

		if Step == 3 then
			LastByte = TileAddress // 16 % 0x100
		elseif Step == 5 then
			LastByte = AddressLatch.ReadAttribute(VideoRamAddress)
		elseif Step == 7 then
			LastByte = TileLow
		end

		const Value, Address = AddressLatch.ReadThroughOpenLatch(PpuBusAddress - PpuBusAddress % 0x100, LastByte)

		PpuBusAddress = Address

		if Step == 1 then
			TileAddress = Value * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
		elseif Step == 3 then
			TilePaletteOffset = GetPaletteOffset(Value)
		elseif Step == 5 then
			TileLow = Value
		else
			TileHigh = Value
		end

		return Value
	end

	const function UpdateState()
		NeedStateUpdate = false

		-- The rendering enabled flag takes effect with a 1 dot delay
		if PrevRenderingEnabled ~= RenderingEnabled then
			PrevRenderingEnabled = RenderingEnabled

			if Scanline < 240 and not PrevRenderingEnabled then
				-- Rendering disabled mid-screen: the bus goes back to v
				SetBusAddress(VideoRamAddress % 0x4000)

				if Cycle >= 65 and Cycle <= 256 then
					-- Disabling rendering during OAM evaluation increments the OAM address
					SpriteRamAddress = (SpriteRamAddress + 1) % 0x100
				end
			end
		end

		if RenderingEnabled ~= (BackgroundEnabled or SpritesEnabled) then
			RenderingEnabled = BackgroundEnabled or SpritesEnabled
			NeedStateUpdate = true
		end

		if UpdateVramAddressDelay > 0 then
			UpdateVramAddressDelay -= 1

			if UpdateVramAddressDelay == 0 then
				const PreviousAddress = VideoRamAddress

				VideoRamAddress = UpdateVramAddress
				TmpVideoRamAddress = VideoRamAddress

				if Scanline >= 240 or not RenderingEnabled then
					-- $2006 writes put the address on the bus only when not rendering
					SetBusAddress(VideoRamAddress % 0x4000)
				elseif IsFetchingTile() then
					FinishFetchAtNewAddress(PreviousAddress)
				end
			else
				NeedStateUpdate = true
			end
		end

		if IgnoreVramRead > 0 then
			IgnoreVramRead -= 1

			if IgnoreVramRead > 0 then
				NeedStateUpdate = true
			end
		end

		if NeedVideoRamIncrement then
			-- The increment after a $2007 access lands 1 dot later
			NeedVideoRamIncrement = false
			UpdateVideoRamAddress()
		end

		if DataReadStateMachine > 0 then
			DataReadStateMachine -= 1

			if DataReadStateMachine == 0 then
				MemoryReadBuffer = ReadVram(PpuBusAddress % 0x4000, PpuDataRead)

				if Cycle % 2 == 1 and Cycle ~= 1 and Cycle ~= 321 and IsFetchingTile() then
					MemoryReadBuffer = FetchThroughOpenLatch()
				end

				NeedVideoRamIncrement = true
			end

			NeedStateUpdate = true
		end

		if DataWriteStateMachine > 0 then
			DataWriteStateMachine -= 1

			if DataWriteStateMachine == 0 then
				VramEpoch += 1

				if PpuBusAddress % 0x4000 >= 0x3F00 then
					WritePaletteRam(PpuBusAddress, DataWriteLatch)
				elseif Scanline >= 240 or not RenderingEnabled then
					CartWriteVram(PpuBusAddress % 0x4000, DataWriteLatch)
				else
					-- During rendering, the address' low byte is written instead of the value
					CartWriteVram(PpuBusAddress % 0x4000, PpuBusAddress % 0x100)
				end

				NeedVideoRamIncrement = true
			end

			NeedStateUpdate = true
		end

		if DotSkipped ~= 0 then
			DotSkipped -= 1
			NeedStateUpdate = NeedStateUpdate or DotSkipped ~= 0
			UpdateProcessSpritesFlag()
		end
	end

	const function Exec()
		CurrentDot += 1

		if Cycle < 340 then
			Cycle += 1

			if Scanline < 240 then
				ProcessScanline()
			elseif Cycle == 1 and Scanline == NmiScanline then
				if not PreventVblFlag then
					VerticalBlank = true

					if NmiOnVerticalBlank then
						SetNmiFlag()
					end
				end

				PreventVblFlag = false
			elseif IsPal and Scanline >= PalSpriteEvalScanline then
				-- PAL does no sprite evaluation on scanlines 265-310; OAMADDR increments every 2 dots
				if Cycle % 0x2 == 0 then
					SpriteRamAddress = (SpriteRamAddress + 1) % 0x100
				end
			end
		else
			ProcessScanlineFirstCycle()
		end

		if NeedStateUpdate then
			UpdateState()
		end
	end

	--[[
		Fast paths for runs of dots with no pending state update. Each is equivalent to calling Exec once
		per dot; they apply only where the per-dot work is known (see RunDots).
	]]

	-- The colors the span drawing uses, after a change of the palette or the grayscale/emphasis bits
	const function UpdateDrawColors()
		DrawColorsVersion = PaletteVersion
		Background.UpdateColors(PaletteRamMask, IntensifyColorBits)

		for Index = 0, 31 do
			const Color = buffer.readu8(PaletteRam, if Index % 4 == 0 then 0 else Index)

			if OutputRgba then
				buffer.writeu32(PixelColors, Index * 4, buffer.readu32(RgbaTable, (bit32.band(Color, PaletteRamMask) + IntensifyColorBits) * 4))
			else
				buffer.writeu16(PixelColors, Index * 2, Color)
			end
		end
	end

	-- v after Tiles (at most 32) coarse X increments
	const function StepCoarseX(Address: number, Tiles: number): number
		const Column = Address % 32 + Tiles

		return if Column < 32 then Address + Tiles else bit32.bxor(Address - Address % 32, 0x0400) + Column - 32
	end

	-- The four fetches of the tile v = Address points at, without side effects: its bit planes
	-- (low plane, high plane * 256), palette offset and pattern address
	const function FetchTile(Address: number, Pages: { number }): (number, number, number)
		const NametableAddress = 0x2000 + Address % 0x1000
		local Base = ChrReadable[NametableAddress // 256]
		const TileIndex = if Base >= 0 then buffer.readu8(CartMemory, Base + NametableAddress % 256) else NametableAddress % 256
		const PatternAddress = TileIndex * 16 + Address // 4096 + BackgroundPatternAddress
		const AttributeAddress = 0x23C0 + (Address % 0x1000 - Address % 0x400) + Address // 128 % 8 * 8 + Address // 4 % 8

		Base = ChrReadable[AttributeAddress // 256]

		const Attribute = if Base >= 0 then buffer.readu8(CartMemory, Base + AttributeAddress % 256) else AttributeAddress % 256
		const PaletteOffset = Attribute // AttributeDivisors[Address // 64 % 2 * 2 + Address // 2 % 2] % 4 * 4
		const PatternOffset = PatternAddress % 256

		Base = Pages[PatternAddress // 256]

		-- The high plane is in the same 256-byte page as the low plane
		if Base >= 0 then
			return buffer.readu8(CartMemory, Base + PatternOffset) + buffer.readu8(CartMemory, Base + PatternOffset + 8) * 256, PaletteOffset, PatternAddress
		end

		return PatternOffset + (PatternOffset + 8) * 256, PaletteOffset, PatternAddress
	end

	-- The page table of the pattern tables when the next whole fetch groups, with NametableReads nametable reads
	-- of tile indices, are plain reads
	const function GetPlainPages(NametableReads: number): { number }?
		if PlainVramRead or (HookA12Only and FastVramRead) then
			return ChrReadable
		elseif GetFetchPages and VideoRamAddress // 32 % 32 < 30 then
			return GetFetchPages(NametableReads, 0x2000 + VideoRamAddress % 0x1000, RunBaseClock + (CurrentDot + 1) * MasterClockDivider)
		end

		return nil
	end

	-- The bus hook for whole fetch groups: A12 is low for a group's 4 nametable dots, then has the value of
	-- its pattern table. The hook only reacts to lows longer than that, so a group between high ones is skipped.
	const function RunA12Hook(GroupDot: number, PatternAddress: number)
		if PatternAddress == LastHookA12 then
			return
		end

		CurrentDot = GroupDot + (if PatternAddress == 0 then 1 else 5)
		SetBusAddress(PatternAddress)
	end

	-- The fetches of Tiles whole background tiles (at least 2) from a tile boundary: the shifters end up
	-- holding the last two
	const function RunTileFetches(Tiles: number, Pages: { number })
		const FirstDot = CurrentDot
		const FirstAddress = VideoRamAddress
		local LastAddress = BackgroundPatternAddress

		if HookA12Only then
			RunA12Hook(FirstDot, BackgroundPatternAddress)
		end

		-- The last two tiles of a line are never drawn: when this run also reaches the end of the next line's
		-- prefetch, which replaces them, they need no fetch
		if Cycle + Tiles * 8 ~= 256 or RunDotCount - (FirstDot + Tiles * 8) < 80 then
			const PreviousPlanes, PreviousPalette = FetchTile(StepCoarseX(FirstAddress, Tiles - 2), Pages)
			const Planes, Palette, PatternAddress = FetchTile(StepCoarseX(FirstAddress, Tiles - 1), Pages)

			LastAddress = PatternAddress + 8
			TileAddress = PatternAddress
			TileLow = Planes % 256
			TileHigh = Planes // 256
			TilePaletteOffset = Palette
			PreviousTilePalette = PreviousPalette
			CurrentTilePalette = Palette
			LowBitShift = PreviousPlanes % 256 * 256 + TileLow
			HighBitShift = PreviousPlanes - PreviousPlanes % 256 + TileHigh
		end

		PpuBusAddress = LastAddress
		VideoRamAddress = StepCoarseX(FirstAddress, Tiles)
		Cycle += Tiles * 8
		CurrentDot = FirstDot + Tiles * 8

		if FinishFetches then
			FinishFetches(Tiles, PpuBusAddress, RunBaseClock + (CurrentDot - 1) * MasterClockDivider)
		end
	end

	-- The sprite fetches from slot FirstSlot to the last, up to dot 320 of a visible line: only the slots that
	-- can hold a sprite are loaded. The garbage nametable reads have no effect of their own.
	const function FetchSprites(FirstSlot: number, Pages: { number })
		const FirstDot = CurrentDot
		const SlotCount = if EvaluatedScanline == Scanline and EvaluatedLarge == LargeSprites then math.max(EvaluatedSprites, FirstSlot) else 8

		if HookA12Only then
			if LargeSprites then
				for Slot = FirstSlot, 7 do
					RunA12Hook(FirstDot + (Slot - FirstSlot) * 8, buffer.readu8(SecondarySpriteRam, Slot * 4 + 1) % 2 * 0x1000)
				end
			else
				RunA12Hook(FirstDot, SpritePatternAddress)
			end
		end

		if FirstSlot == 0 then
			SpriteCount = 0
			VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0xFBE0), bit32.band(TmpVideoRamAddress, 0x041F))
		end

		SecondaryOamAddress = 31
		buffer.copy(SpriteEntry, 0, SecondarySpriteRam, 28, 4)
		Sprite0Visible = Sprite0Added
		SpriteRamAddress = 0

		for Slot = FirstSlot, SlotCount - 1 do
			LoadSprite(Slot, buffer.readu32(SecondarySpriteRam, Slot * 4), Pages)
		end

		for Slot = SlotCount, LoadedSprites - 1 do
			SpriteTileLow[Slot] = 0
			SpriteTileHigh[Slot] = 0
			SpriteShifterList[Slot] = SpriteShifterDone
		end

		LoadedSprites = SlotCount
		SpriteIndex = 8
		Cycle = 320
		CurrentDot = FirstDot + (8 - FirstSlot) * 8

		if FinishFetches or CurrentDot == RunDotCount then
			const Entry = buffer.readu32(SpriteEntry, 0)
			const LastAddress = GetSpriteTileAddress(Entry % 0x100, Entry // 0x100 % 0x100, Entry // 0x10000 % 0x100)

			PpuBusAddress = LastAddress + 8

			if FinishFetches then
				FinishFetches((8 - FirstSlot) * 2, PpuBusAddress, RunBaseClock + (CurrentDot - 3) * MasterClockDivider)
			end
		end
	end

	-- Dots 337-340 of a visible line and the next line's dot 0 with rendering on: two unused nametable
	-- fetches, then the sprite shifters get ready for the next line
	const function RunLineEnd()
		const FirstDot = CurrentDot

		CurrentDot = FirstDot + 1
		TileAddress = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

		if not PlainVramRead and not HookA12Only then
			CurrentDot = FirstDot + 3
			TileAddress = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)
		end

		ActiveSpriteShifters = 0
		SecondaryOamAddress = 0

		for Index = 0, LoadedSprites - 1 do
			const Entry = SpriteShifterList[Index]

			if Entry ~= SpriteShifterDone then
				const Bit = SlotBits[Entry % 8]

				if not bit32.btest(ExpiredSpriteShifters, Bit) then
					CountingSpriteShifters = bit32.bor(CountingSpriteShifters, Bit)
				elseif not bit32.btest(CountingSpriteShifters, Bit) then
					ActiveSpriteShifters = bit32.bor(ActiveSpriteShifters, Bit)
				end
			end
		end

		UpdateProcessSpritesFlag()
		CurrentDot = FirstDot + 5
		ProcessScanlineFirstCycle()
	end

	-- The 8 background pixels (packed as in TilePatterns) and their tiles' palettes from pixel Offset of the
	-- span starting at the shifters' current state
	const function GetSpanBackground(Offset: number, Pages: { number }): (number, number, number)
		const Tile = Offset // 8
		local FirstPlanes: number
		local FirstPalette: number
		local SecondPlanes: number
		local SecondPalette: number

		if Tile == 0 then
			FirstPlanes = LowBitShift // 256 + HighBitShift // 256 * 256
			FirstPalette = PreviousTilePalette
		elseif Tile == 1 then
			FirstPlanes = LowBitShift % 256 + HighBitShift % 256 * 256
			FirstPalette = CurrentTilePalette
		else
			FirstPlanes, FirstPalette = FetchTile(StepCoarseX(VideoRamAddress, Tile - 2), Pages)
		end

		if Tile == 0 then
			SecondPlanes = LowBitShift % 256 + HighBitShift % 256 * 256
			SecondPalette = CurrentTilePalette
		else
			SecondPlanes, SecondPalette = FetchTile(StepCoarseX(VideoRamAddress, Tile - 1), Pages)
		end

		const Pixels = buffer.readu16(TilePatterns, FirstPlanes * 2) * 65536 + buffer.readu16(TilePatterns, SecondPlanes * 2)

		return bit32.rshift(Pixels, 16 - Offset % 8 * 2) % 65536, FirstPalette, SecondPalette
	end

	-- Sprite shifters over the span's dots Cycle+1 .. LastDot: sprites are painted over the background from the
	-- lowest priority slot up, a slot behind the background putting the background's pixels back
	const function RunSpanSprites(LastDot: number, Pages: { number })
		local Shifting = ActiveSpriteShifters
		local Remaining = Shifting

		while Remaining ~= 0 do
			const Slot = 31 - bit32.countlz(Remaining)

			Remaining -= SlotBits[Slot]
			SpanSpriteStart[Slot] = Cycle
		end

		while NextSpriteShifterCycle > Cycle and NextSpriteShifterCycle <= LastDot do
			const Slot = SpriteShifterList[NextSpriteShifter] % 8
			const Bit = SlotBits[Slot]

			if bit32.btest(CountingSpriteShifters, Bit) then
				if not bit32.btest(Shifting, Bit) then
					Shifting += Bit
					SpanSpriteStart[Slot] = NextSpriteShifterCycle - 1
				end

				ExpiredSpriteShifters = bit32.bor(ExpiredSpriteShifters, Bit)
				CountingSpriteShifters -= Bit
			end

			NextSpriteShifter += 1
			NextSpriteShifterCycle = SpriteShifterList[NextSpriteShifter] // 16
		end

		if not ProcessSprites then
			ActiveSpriteShifters = Shifting

			return
		end

		const RowStart = Scanline * 256
		local IsPainted = false

		ActiveSpriteShifters = 0

		while Shifting ~= 0 do
			const Slot = 31 - bit32.countlz(Shifting)
			const Start = SpanSpriteStart[Slot]
			const Low = SpriteTileLow[Slot]
			const High = SpriteTileHigh[Slot]
			const Overrun = Start + 8 - LastDot
			-- The sprite's pixels in this span, past the left clip
			local Pattern = buffer.readu16(TilePatterns, (High * 256 + Low) * 2)

			Shifting -= SlotBits[Slot]

			if Overrun > 0 then
				const Shifts = bit32.lshift(1, 8 - Overrun)
				const ShiftedLow = Low * Shifts % 256
				const ShiftedHigh = High * Shifts % 256

				SpriteTileLow[Slot] = ShiftedLow
				SpriteTileHigh[Slot] = ShiftedHigh
				Pattern -= Pattern % bit32.lshift(1, Overrun * 2)

				if ShiftedLow + ShiftedHigh ~= 0 then
					ActiveSpriteShifters += SlotBits[Slot]
				end
			else
				SpriteTileLow[Slot] = 0
				SpriteTileHigh[Slot] = 0
			end

			if Start < MinimumDrawSpriteCycle then
				Pattern = if Start + 8 <= MinimumDrawSpriteCycle then 0 else Pattern % bit32.lshift(1, (Start + 8 - MinimumDrawSpriteCycle) * 2)
			end

			if Pattern == 0 then
				continue
			end

			const IsBehind = SpriteTilePriority[Slot]
			const CanHit = Slot == 0 and Sprite0Visible and not Sprite0Hit

			if CanHit or (IsBehind and DrawPixels) then
				const UnclippedPixels, FirstPalette, SecondPalette = GetSpanBackground(Start - Cycle + XScroll, Pages)
				local Pixels = UnclippedPixels

				if Start < MinimumDrawBgCycle then
					Pixels %= bit32.lshift(1, (Start + 8 - MinimumDrawBgCycle) * 2)
				end

				-- Both bits of each pixel where the background and the sprite are opaque
				const Covered = bit32.band(bit32.bor(Pixels, Pixels // 2), bit32.bor(Pattern, Pattern // 2), 0x5555) * 3

				if Covered ~= 0 then
					-- Sprite 0 hit: not at x=255
					if CanHit and (Start < 248 or Covered // bit32.lshift(1, (Start - 247) * 2) ~= 0) then
						Sprite0Hit = true
					end

					if IsBehind then
						if IsPainted and DrawPixels then
							const FirstCount = 8 - (Start - Cycle + XScroll) % 8

							for Pixel = 0, 7 do
								const Shift = 14 - Pixel * 2

								if bit32.btest(bit32.rshift(Covered, Shift), 3) then
									const Index = bit32.rshift(Pixels, Shift) % 4 + (if Pixel < FirstCount then FirstPalette else SecondPalette)

									if OutputRgba then
										buffer.writeu32(CurrentBuffer, (RowStart + Start + Pixel) * 4, buffer.readu32(PixelColors, Index * 4))
									else
										buffer.writeu16(CurrentBuffer, (RowStart + Start + Pixel) * 2, buffer.readu16(PixelColors, Index * 2))
									end
								end
							end
						end

						Pattern = bit32.band(Pattern, bit32.bnot(Covered))
					end
				end
			end

			if DrawPixels and Pattern ~= 0 then
				const SpritePalette = SpriteTilePalette[Slot]
				local Position = RowStart + Start

				IsPainted = true

				while Pattern ~= 0 do
					const Color = Pattern // 0x4000

					if Color ~= 0 then
						if OutputRgba then
							buffer.writeu32(CurrentBuffer, Position * 4, buffer.readu32(PixelColors, (SpritePalette + Color) * 4))
						else
							buffer.writeu16(CurrentBuffer, Position * 2, buffer.readu16(PixelColors, (SpritePalette + Color) * 2))
						end
					end

					Pattern = Pattern % 0x4000 * 4
					Position += 1
				end
			end
		end

		ProcessSprites = SpriteCount > 0 or ActiveSpriteShifters ~= 0
	end

	-- A run of whole tiles from dot Cycle+1 (at a tile boundary) up to LastDot, when the fetches are plain and
	-- the background cache has the line. False when nothing was done.
	const function RenderSpan(LastDot: number): boolean
		const FirstDot = CurrentDot
		local Tiles = (LastDot - Cycle) // 8

		-- MesenCE's emphasis updates look back at the last two pixels: near the end of a run they go through
		-- StorePixel
		if OutputRgba and RunDotCount - (FirstDot + Tiles * 8) < 3 then
			Tiles -= 1

			if Tiles < 2 then
				return false
			end
		end

		local Pages = GetPlainPages(Tiles)

		if not Pages and GetFetchPages and Tiles > 2 then
			Tiles -= 1
			Pages = GetPlainPages(Tiles)
		end

		if not Pages then
			return false
		end

		const RowStart = Scanline * 256

		if DrawPixels then
			if DrawColorsVersion ~= PaletteVersion then
				UpdateDrawColors()
			end

			const FirstTile = LowBitShift // 256 + (HighBitShift - HighBitShift % 256) + PreviousTilePalette * 65536
			const SecondTile = LowBitShift % 256 + HighBitShift % 256 * 256 + CurrentTilePalette * 65536

			if not Background.DrawSpan(CurrentBuffer, RowStart + Cycle, Tiles * 8, VideoRamAddress, XScroll, Pages, BackgroundPatternAddress, FirstTile, SecondTile, VramEpoch) then
				return false
			end

			if Cycle < MinimumDrawBgCycle then
				FillPixels(RowStart, MinimumDrawBgCycle, buffer.readu8(PaletteRam, 0))
			end
		end

		const SpanEnd = Cycle + Tiles * 8

		if ActiveSpriteShifters ~= 0 or (NextSpriteShifterCycle > Cycle and NextSpriteShifterCycle <= SpanEnd) then
			RunSpanSprites(SpanEnd, Pages)
		end

		RunTileFetches(Tiles, Pages)

		if Cycle == 256 then
			IncVerticalScrolling()
		end

		return true
	end

	-- The color pairs whole-tile drawing without a span uses, after a palette or grayscale/emphasis change
	const function UpdatePairColors()
		-- Index mode: two uint16 palette values per entry (4 bytes); RGBA mode: two RGBA colors (8 bytes)
		PairColorsVersion = PaletteVersion

		const Backdrop = buffer.readu8(PaletteRam, 0)

		for Palette = 0, 12, 4 do
			for Pair = 0, 15 do
				const First = bit32.rshift(Pair, 2)
				const Second = Pair % 0x4
				const FirstColor = if First == 0 then Backdrop else buffer.readu8(PaletteRam, Palette + First)
				const SecondColor = if Second == 0 then Backdrop else buffer.readu8(PaletteRam, Palette + Second)

				if OutputRgba then
					const Entry = (Palette * 16 + Pair * 4) * 2

					buffer.writeu32(PairColors, Entry, buffer.readu32(RgbaTable, (bit32.band(FirstColor, PaletteRamMask) + IntensifyColorBits) * 4))
					buffer.writeu32(PairColors, Entry + 4, buffer.readu32(RgbaTable, (bit32.band(SecondColor, PaletteRamMask) + IntensifyColorBits) * 4))
				else
					buffer.writeu32(PairColors, Palette * 16 + Pair * 4, bit32.bor(FirstColor, bit32.lshift(SecondColor, 16)))
				end
			end
		end
	end

	-- Visible dots Cycle+1 .. Cycle+Count (all <= 256) of a rendering line (Exec -> ProcessScanline inlined).
	-- Whole tiles on lines without sprites are done 8 dots at a time.
	const function RenderVisibleDots(Count: number)
		local Low = LowBitShift
		local High = HighBitShift
		const RowOffset = Scanline * 256 - 1
		const FirstDot = Cycle + 1
		-- Fine X is fixed during a run (it only changes on CPU writes): the shifter bits of the tile's 8
		-- pixels, and which pixel pairs still use the previous tile's palette
		const ScrollDivisor = ScrollDivisors[XScroll]
		const PixelDivisor = ScrollDivisor * 128
		const PreviousCount = 8 - XScroll
		const SecondPairPrevious = 2 < PreviousCount
		const ThirdPairPrevious = 4 < PreviousCount
		const FourthPairPrevious = 6 < PreviousCount

		const LastDot = Cycle + Count

		while Cycle < LastDot do
			-- Runs of whole tiles: the background is copied from the cache and the sprites are laid over it
			if Cycle % 8 == 0 and LastDot - Cycle >= 16 and MinimumDrawBgCycle <= 8 and DotSkipped == 0 then
				LowBitShift = Low
				HighBitShift = High

				if RenderSpan(LastDot) then
					Low = LowBitShift
					High = HighBitShift

					continue
				end
			end

			if Cycle % 8 == 0 and Cycle + 8 <= LastDot and not (ProcessSprites and NextSpriteShifterCycle > Cycle and NextSpriteShifterCycle <= Cycle + 8) then
				if PairColorsVersion ~= PaletteVersion then
					UpdatePairColors()
				end

				const TileDot = CurrentDot
				-- One tile (dots Cycle+1 .. Cycle+8) with no sprite shifter starting inside it. Background pixels
				-- come from the shifters as they are now, the first 8 - XScroll with the previous tile's palette.
				const Pattern = buffer.readu16(TilePatterns, (High // ScrollDivisor % 256 * 256 + Low // ScrollDivisor % 256) * 2)

				-- Every active sprite shifter outputs its remaining pixels and is empty after 8 shifts; at each
				-- dot the lowest slot with an opaque pixel wins
				local HasSpritePixels = false

				if ProcessSprites and ActiveSpriteShifters ~= 0 then
					for Pixel = 1, 8 do
						TileSpriteColor[Pixel] = 0
					end

					local Remaining = ActiveSpriteShifters

					while Remaining ~= 0 do
						const Slot = 31 - bit32.countlz(Remaining)

						Remaining -= SlotBits[Slot]

						const SpritePattern = buffer.readu16(TilePatterns, (SpriteTileHigh[Slot] * 256 + SpriteTileLow[Slot]) * 2)

						if SpritePattern ~= 0 then
							HasSpritePixels = true

							for Pixel = 1, 8 do
								const SpriteColor = bit32.rshift(SpritePattern, 16 - Pixel * 2) % 0x4

								if SpriteColor ~= 0 then
									TileSpriteSlot[Pixel] = Slot
									TileSpriteColor[Pixel] = SpriteColor
								end
							end
						end

						SpriteTileLow[Slot] = 0
						SpriteTileHigh[Slot] = 0
					end

					ActiveSpriteShifters = 0
					ProcessSprites = SpriteCount > 0
				end

				if not HasSpritePixels and not DrawPixels then
					-- Nothing to draw and no sprite pixel to test for a sprite 0 hit
				elseif not HasSpritePixels and Cycle >= MinimumDrawBgCycle and not bit32.btest(XScroll, 1) then
					-- Background only, no clipping, palette boundary on a pixel pair: write 2 pixels at a time
					const Entry1 = PreviousTilePalette * 16 + Pattern // 4096 * 4
					const Entry2 = (if SecondPairPrevious then PreviousTilePalette else CurrentTilePalette) * 16 + Pattern // 256 % 16 * 4
					const Entry3 = (if ThirdPairPrevious then PreviousTilePalette else CurrentTilePalette) * 16 + Pattern // 16 % 16 * 4
					const LastPalette = if FourthPairPrevious then PreviousTilePalette else CurrentTilePalette
					const Entry4 = LastPalette * 16 + Pattern % 16 * 4

					if OutputRgba then
						const Base = (RowOffset + Cycle + 1) * 4

						buffer.writeu32(CurrentBuffer, Base, buffer.readu32(PairColors, Entry1 * 2))
						buffer.writeu32(CurrentBuffer, Base + 4, buffer.readu32(PairColors, Entry1 * 2 + 4))
						buffer.writeu32(CurrentBuffer, Base + 8, buffer.readu32(PairColors, Entry2 * 2))
						buffer.writeu32(CurrentBuffer, Base + 12, buffer.readu32(PairColors, Entry2 * 2 + 4))
						buffer.writeu32(CurrentBuffer, Base + 16, buffer.readu32(PairColors, Entry3 * 2))
						buffer.writeu32(CurrentBuffer, Base + 20, buffer.readu32(PairColors, Entry3 * 2 + 4))
						buffer.writeu32(CurrentBuffer, Base + 24, buffer.readu32(PairColors, Entry4 * 2))
						buffer.writeu32(CurrentBuffer, Base + 28, buffer.readu32(PairColors, Entry4 * 2 + 4))

						-- Pixels 7 and 8 are the trailing pixels
						const Seventh = Pattern // 4 % 4
						const Eighth = Pattern % 4

						TrailingPosition1 = RowOffset + Cycle + 7
						TrailingValue1 = buffer.readu8(PaletteRam, if Seventh == 0 then 0 else LastPalette + Seventh)
						TrailingPosition2 = RowOffset + Cycle + 8
						TrailingValue2 = buffer.readu8(PaletteRam, if Eighth == 0 then 0 else LastPalette + Eighth)
					else
						const Base = (RowOffset + Cycle + 1) * 2

						buffer.writeu32(CurrentBuffer, Base, buffer.readu32(PairColors, Entry1))
						buffer.writeu32(CurrentBuffer, Base + 4, buffer.readu32(PairColors, Entry2))
						buffer.writeu32(CurrentBuffer, Base + 8, buffer.readu32(PairColors, Entry3))
						buffer.writeu32(CurrentBuffer, Base + 12, buffer.readu32(PairColors, Entry4))
					end
				else
					for Pixel = 1, 8 do
						const Dot = Cycle + Pixel
						local BackgroundColor = 0

						if Dot > MinimumDrawBgCycle then
							BackgroundColor = bit32.rshift(Pattern, 16 - Pixel * 2) % 0x4
						end

						local Index = if BackgroundColor ~= 0 then (if Pixel <= PreviousCount then PreviousTilePalette else CurrentTilePalette) + BackgroundColor else 0

						if HasSpritePixels then
							const SpriteColor = TileSpriteColor[Pixel]

							if SpriteColor ~= 0 and Dot > MinimumDrawSpriteCycle and SpritesEnabled then
								const Slot = TileSpriteSlot[Pixel]

								if Sprite0Visible and Slot == 0 and BackgroundColor ~= 0 and Dot ~= 256 and BackgroundEnabled and not Sprite0Hit and Dot > MinimumDrawSpriteStandardCycle then
									Sprite0Hit = true
								end

								if BackgroundColor == 0 or not SpriteTilePriority[Slot] then
									Index = SpriteTilePalette[Slot] + SpriteColor
								end
							end
						end

						StorePixel(RowOffset + Dot, buffer.readu8(PaletteRam, Index))
					end
				end

				-- Fetches at dots 1, 3, 5 and 7 of the tile; increment and reload at dot 8
				-- (v's fields are disjoint bits, so they combine by addition)
				const NametableAddress = 0x2000 + VideoRamAddress % 0x1000
				-- The attribute quadrant: bit 1 of coarse Y (v bit 6) and of coarse X (v bit 1)
				const AttributeDivisor = AttributeDivisors[VideoRamAddress // 64 % 2 * 2 + VideoRamAddress // 2 % 2]
				const AttributeAddress = 0x23C0 + (VideoRamAddress % 0x1000 - VideoRamAddress % 0x400) + (VideoRamAddress // 128 % 8) * 8 + VideoRamAddress // 4 % 8
				-- A12-only hooks see no change when every fetch of the tile keeps A12 low
				local PatternPages: { number }? = nil
				if PlainVramRead or (HookA12Only and FastVramRead and LastHookA12 == 0 and BackgroundPatternAddress == 0) then
					PatternPages = ChrReadable
				elseif GetFetchPages and VideoRamAddress // 32 % 32 < 30 then
					PatternPages = GetFetchPages(1, NametableAddress, RunBaseClock + (TileDot + 1) * MasterClockDivider)
				end

				if PatternPages then
					-- Same reads without the call: plain CHR/nametable pages, nobody watching the bus
					local Base = ChrReadable[NametableAddress // 256]
					const TileIndex = if Base >= 0 then buffer.readu8(CartMemory, Base + NametableAddress % 256) else NametableAddress % 256

					TileAddress = TileIndex * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
					Base = ChrReadable[AttributeAddress // 256]

					const Attribute = if Base >= 0 then buffer.readu8(CartMemory, Base + AttributeAddress % 256) else AttributeAddress % 256

					TilePaletteOffset = Attribute // AttributeDivisor % 4 * 4
					Base = PatternPages[TileAddress // 256]

					const HighAddress = TileAddress + 8

					if Base >= 0 then
						TileLow = buffer.readu8(CartMemory, Base + TileAddress % 256)
						-- The high plane is in the same 256-byte page as the low plane
						TileHigh = buffer.readu8(CartMemory, Base + HighAddress % 256)
					else
						TileLow = TileAddress % 256
						TileHigh = HighAddress % 256
					end

					PpuBusAddress = HighAddress
					if FinishFetches then
						FinishFetches(1, HighAddress, RunBaseClock + (TileDot + 7) * MasterClockDivider)
					end
				else
					CurrentDot = TileDot + 1

					const TileIndex = ReadVram(NametableAddress, PpuRenderingRead)

					TileAddress = TileIndex * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
					CurrentDot = TileDot + 3
					TilePaletteOffset = ReadVram(AttributeAddress, PpuRenderingRead) // AttributeDivisor % 4 * 4
					CurrentDot = TileDot + 5
					TileLow = ReadVram(TileAddress, PpuRenderingRead)
					CurrentDot = TileDot + 7
					TileHigh = ReadVram(TileAddress + 8, PpuRenderingRead)
				end

				Cycle += 8
				CurrentDot = TileDot + 8
				-- IncHorizontalScrolling
				if VideoRamAddress % 32 == 31 then
					VideoRamAddress = bit32.bxor(bit32.band(VideoRamAddress, 0xFFE0), 0x0400)
				else
					VideoRamAddress += 1
				end

				if Cycle == 256 then
					IncVerticalScrolling()
				end

				High = High % 256 * 256 + TileHigh
				Low = Low % 256 * 256 + TileLow
				PreviousTilePalette = CurrentTilePalette
				CurrentTilePalette = TilePaletteOffset

				continue
			end

			Cycle += 1
			CurrentDot += 1

			if NextSpriteShifterCycle == Cycle then
				ProcessSpriteShifters()
			end

			-- GetPixelColor
			local SpriteBgColor = 0

			if Cycle > MinimumDrawBgCycle then
				SpriteBgColor = Low // PixelDivisor % 2 + High // PixelDivisor % 2 * 2
			end

			local Color = -1

			if ProcessSprites then
				local SpriteSlot = -1
				local SpriteColor = 0
				local Remaining = ActiveSpriteShifters

				while Remaining ~= 0 do
					const Slot = 31 - bit32.countlz(Remaining)

					Remaining -= SlotBits[Slot]

					const SpriteLow = SpriteTileLow[Slot]
					const SpriteHigh = SpriteTileHigh[Slot]
					const PixelColor = SpriteHigh // 128 * 2 + SpriteLow // 128

					if PixelColor ~= 0 then
						SpriteSlot = Slot
						SpriteColor = PixelColor
					end

					const ShiftedLow = SpriteLow * 2 % 256
					const ShiftedHigh = SpriteHigh * 2 % 256

					SpriteTileLow[Slot] = ShiftedLow
					SpriteTileHigh[Slot] = ShiftedHigh

					if ShiftedLow + ShiftedHigh == 0 then
						ActiveSpriteShifters = bit32.band(ActiveSpriteShifters, SlotMasks[Slot])
						ProcessSprites = SpriteCount > 0 or ActiveSpriteShifters ~= 0
					end
				end

				if Cycle > MinimumDrawSpriteCycle and SpritesEnabled and SpriteColor ~= 0 then
					if Sprite0Visible and SpriteSlot == 0 and SpriteBgColor ~= 0 and Cycle ~= 256 and BackgroundEnabled and not Sprite0Hit and Cycle > MinimumDrawSpriteStandardCycle then
						Sprite0Hit = true
					end

					if SpriteBgColor == 0 or not SpriteTilePriority[SpriteSlot] then
						Color = SpriteTilePalette[SpriteSlot] + SpriteColor
					end
				end
			end

			if Color < 0 then
				Color = (if XScroll + (Cycle - 1) % 0x8 < 8 then PreviousTilePalette else CurrentTilePalette) + SpriteBgColor
			end

			StorePixel(RowOffset + Cycle, buffer.readu8(PaletteRam, if bit32.btest(Color, 0x03) then Color else 0))

			-- ShiftTileRegisters
			Low = Low * 2 % 0x10000
			High = High * 2 % 0x10000 + 1

			-- Scrolling increments and LoadTileInfo
			const Step = Cycle % 0x8

			if Step == 0 then
				IncHorizontalScrolling()

				if Cycle == 256 then
					IncVerticalScrolling()
				end

				High = High - High % 256 + TileHigh
				Low = Low - Low % 256 + TileLow
				PreviousTilePalette = CurrentTilePalette
				CurrentTilePalette = TilePaletteOffset
			elseif Step == 1 then
				const TileIndex = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

				TileAddress = TileIndex * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
			elseif Step == 3 then
				const AttributeDivisor = AttributeDivisors[VideoRamAddress // 64 % 2 * 2 + VideoRamAddress // 2 % 2]
				const AttributeAddress = 0x23C0 + (VideoRamAddress % 0x1000 - VideoRamAddress % 0x400) + VideoRamAddress // 128 % 8 * 8 + VideoRamAddress // 4 % 8

				TilePaletteOffset = ReadVram(AttributeAddress, PpuRenderingRead) // AttributeDivisor % 4 * 4
			elseif Step == 5 then
				TileLow = ReadVram(TileAddress, PpuRenderingRead)
			elseif Step == 7 then
				TileHigh = ReadVram(TileAddress + 8, PpuRenderingRead)
			end
		end

		LowBitShift = Low
		HighBitShift = High
		EvaluateSprites(FirstDot, Cycle)

		if Cycle == 256 then
			SecondaryOamAddress = 0
		end
	end

	-- Dots Cycle+1 .. Cycle+Count (within 257-320) of a rendering line: sprite tile fetches
	-- (ProcessScanline's 257-320 branch)
	const function FetchSpriteDots(Count: number)
		const LastDot = Cycle + Count

		while Cycle < LastDot do
			const Slot = (Cycle - 256) // 8

			-- Whole slots, with the secondary OAM address where continuous rendering has it
			if Scanline ~= -1 and Cycle % 8 == 0 and Cycle + 8 <= LastDot and SecondaryOamAddress == math.max(Slot * 4 - 1, 0) then
				if LastDot == 320 then
					if const Pages = GetPlainPages((8 - Slot) * 2) then
						FetchSprites(Slot, Pages)

						return
					end
				end

				-- Dots 257+8n .. 264+8n: garbage nametable fetches at the slot's dots 1 and 3, the pattern
				-- fetches at dot 5. OAMADDR is held at 0.
				const SlotDot = CurrentDot

				Sprite0Visible = Sprite0Added
				SpriteRamAddress = 0

				Cycle += 1
				CurrentDot = SlotDot + 1
				ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

				if Cycle == 257 then
					SpriteIndex = 0
					SpriteCount = 0
					VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0xFBE0), bit32.band(TmpVideoRamAddress, 0x041F))
				end

				SecondaryOamAddress = Slot * 4 + 3
				buffer.copy(SpriteEntry, 0, SecondarySpriteRam, Slot * 4, 4)
				Cycle += 2
				CurrentDot = SlotDot + 3
				ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

				Cycle += 2
				CurrentDot = SlotDot + 5
				LoadSprite(Slot, buffer.readu32(SpriteEntry, 0), nil)

				Cycle += 3
				CurrentDot = SlotDot + 8

				continue
			end

			Cycle += 1
			CurrentDot += 1
			Sprite0Visible = Sprite0Added
			-- OAMADDR is held at 0 during the sprite fetches
			SpriteRamAddress = 0

			const Step = (Cycle - 257) % 8

			if Step == 0 or Step == 2 then
				-- Garbage nametable fetches (needed for MC-ACC IRQs)
				ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)
			elseif Step == 4 then
				LoadSprite(Slot, buffer.readu32(SpriteEntry, 0), nil)
			end

			if Scanline == -1 and Cycle >= 280 and Cycle <= 304 then
				VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0x841F), bit32.band(TmpVideoRamAddress, 0x7BE0))
			end

			ReadSpriteEntry(Step)

			if Cycle == 257 then
				SpriteIndex = 0
				SpriteCount = 0
				VideoRamAddress = bit32.bor(bit32.band(VideoRamAddress, 0xFBE0), bit32.band(TmpVideoRamAddress, 0x041F))
			end
		end
	end

	-- Dots Cycle+1 .. Cycle+Count (within 321-336) of a rendering line: the next line's first two tiles
	const function PrefetchTileDots(Count: number)
		const LastDot = Cycle + Count

		if Count == 16 then
			if const Pages = GetPlainPages(2) then
				SecondaryOamAddress = math.min(SecondaryOamAddress + 1, 0x20)
				RunTileFetches(2, Pages)

				return
			end
		end

		while Cycle < LastDot do
			if Cycle % 0x8 == 0 and Cycle + 8 <= LastDot then
				-- A whole tile (dots 321-328 or 329-336): fetches at its dots 1, 3, 5 and 7; the shifters
				-- shift 8 times and reload after the coarse X increment on its last dot
				const TileDot = CurrentDot

				if Cycle == 320 then
					SecondaryOamAddress = math.min(SecondaryOamAddress + 1, 0x20)
				end

				Cycle += 1
				CurrentDot = TileDot + 1

				const TileIndex = ReadVram(0x2000 + VideoRamAddress % 0x1000, PpuRenderingRead)

				TileAddress = TileIndex * 16 + VideoRamAddress // 4096 + BackgroundPatternAddress
				Cycle += 2
				CurrentDot = TileDot + 3

				const AttributeDivisor = AttributeDivisors[VideoRamAddress // 64 % 2 * 2 + VideoRamAddress // 2 % 2]
				const AttributeAddress = 0x23C0 + (VideoRamAddress % 0x1000 - VideoRamAddress % 0x400) + VideoRamAddress // 128 % 8 * 8 + VideoRamAddress // 4 % 8

				TilePaletteOffset = ReadVram(AttributeAddress, PpuRenderingRead) // AttributeDivisor % 4 * 4
				Cycle += 2
				CurrentDot = TileDot + 5
				TileLow = ReadVram(TileAddress, PpuRenderingRead)
				Cycle += 2
				CurrentDot = TileDot + 7
				TileHigh = ReadVram(TileAddress + 8, PpuRenderingRead)
				Cycle += 1
				CurrentDot = TileDot + 8
				IncHorizontalScrolling()
				HighBitShift = HighBitShift % 256 * 256 + TileHigh
				LowBitShift = LowBitShift % 256 * 256 + TileLow
				PreviousTilePalette = CurrentTilePalette
				CurrentTilePalette = TilePaletteOffset

				continue
			end

			Cycle += 1
			CurrentDot += 1

			if Cycle == 321 then
				SecondaryOamAddress = math.min(SecondaryOamAddress + 1, 0x20)
			elseif Cycle == 328 or Cycle == 336 then
				IncHorizontalScrolling()
			end

			ShiftTileRegisters()
			LoadTileInfo()
		end
	end

	-- Visible dots Cycle+1 .. Cycle+Count (all <= 256) of a line with rendering disabled: every pixel is the
	-- backdrop (or the palette entry v points at), and only the sprite shifter counters change
	const function FillDisabledDots(Count: number)
		CurrentDot += Count

		const LastCycle = Cycle + Count
		const ColorIndex = if bit32.band(VideoRamAddress, 0x3F00) == 0x3F00 then VideoRamAddress % 0x20 else 0
		const Color = buffer.readu8(PaletteRam, ColorIndex)
		const RowOffset = bit32.lshift(Scanline, 8) - 1

		if DrawPixels then
			FillPixels(RowOffset + Cycle + 1, Count, Color)

			if Count >= 2 then
				TrailingPosition1 = RowOffset + LastCycle - 1
				TrailingValue1 = Color
			else
				TrailingPosition1 = TrailingPosition2
				TrailingValue1 = TrailingValue2
			end

			TrailingPosition2 = RowOffset + LastCycle
			TrailingValue2 = Color
		end

		while NextSpriteShifterCycle > Cycle and NextSpriteShifterCycle <= LastCycle do
			Cycle = NextSpriteShifterCycle
			ProcessSpriteShifters()
		end

		Cycle = LastCycle
	end

	const function RunDots(Count: number)
		local Dots = Count

		while Dots > 0 do
			if NeedStateUpdate or Cycle == 340 then
				Exec()
				Dots -= 1
			elseif Scanline >= 240 then
				-- Post-render and vblank lines: only dot 1 of the NMI line and PAL's OAMADDR increments act
				if Scanline == NmiScanline and Cycle == 0 then
					Exec()
					Dots -= 1
				else
					const LastCycle = math.min(340, Cycle + Dots)

					if IsPal and Scanline >= PalSpriteEvalScanline then
						const Increments = LastCycle // 2 - Cycle // 2

						SpriteRamAddress = (SpriteRamAddress + Increments) % 0x100
					end

					CurrentDot += LastCycle - Cycle
					Dots -= LastCycle - Cycle
					Cycle = LastCycle
				end
			elseif Scanline >= 0 and Cycle < 256 then
				const Run = math.min(Dots, 256 - Cycle)

				if PrevRenderingEnabled then
					RenderVisibleDots(Run)
				else
					FillDisabledDots(Run)
				end

				Dots -= Run
			elseif PrevRenderingEnabled then
				if Cycle >= 256 and Cycle < 320 then
					const Run = math.min(Dots, 320 - Cycle)

					FetchSpriteDots(Run)
					Dots -= Run
				elseif Cycle >= 320 and Cycle < 336 then
					const Run = math.min(Dots, 336 - Cycle)

					PrefetchTileDots(Run)
					Dots -= Run
				elseif Cycle == 336 and Dots >= 5 and Scanline >= 0 and RenderingEnabled then
					RunLineEnd()
					Dots -= 5
				else
					Exec()
					Dots -= 1
				end
			else
				-- Rendering disabled outside the visible pixels: only dots 1 (pre-render), 257 and 339 act
				const NextActive = if Scanline == -1 and Cycle < 1 then 1 elseif Cycle < 257 then 257 elseif Cycle < 339 then 339 else 340

				if Cycle + 1 == NextActive then
					Exec()
					Dots -= 1
				else
					const Skip = math.min(Dots, NextActive - 1 - Cycle)

					Cycle += Skip
					CurrentDot += Skip
					Dots -= Skip
				end
			end
		end
	end

	-- NsfPpu::Run: each dot only advances the position; dot 0 still runs ProcessScanlineFirstCycle
	const function RunNsfDots(Count: number)
		local Dots = Count

		while Dots > 0 do
			if Cycle == 340 then
				CurrentDot += 1
				ProcessScanlineFirstCycle()
				Dots -= 1
			else
				const Step = math.min(Dots, 340 - Cycle)

				Cycle += Step
				CurrentDot += Step
				Dots -= Step
			end
		end
	end

	const function SetControlRegister(Value: number)
		TmpVideoRamAddress = bit32.bor(bit32.band(TmpVideoRamAddress, 0xF3FF), bit32.lshift(Value % 0x4, 10))

		VerticalWrite = bit32.btest(Value, 0x04)
		SpritePatternAddress = if bit32.btest(Value, 0x08) then 0x1000 else 0
		BackgroundPatternAddress = if bit32.btest(Value, 0x10) then 0x1000 else 0
		LargeSprites = bit32.btest(Value, 0x20)
		NmiOnVerticalBlank = bit32.btest(Value, 0x80)

		-- Toggling NMI output during vblank can trigger several NMIs
		if not NmiOnVerticalBlank then
			ClearNmiFlag()
		elseif VerticalBlank then
			SetNmiFlag()
		end
	end

	const function SetMaskRegister(Value: number)
		Grayscale = bit32.btest(Value, 0x01)
		BackgroundMask = bit32.btest(Value, 0x02)
		SpriteMask = bit32.btest(Value, 0x04)
		BackgroundEnabled = bit32.btest(Value, 0x08)
		SpritesEnabled = bit32.btest(Value, 0x10)
		IntensifyBlue = bit32.btest(Value, 0x80)

		if IsNtsc then
			IntensifyRed = bit32.btest(Value, 0x20)
			IntensifyGreen = bit32.btest(Value, 0x40)
		else
			-- PAL and Dendy swap the red and green emphasis bits
			IntensifyRed = bit32.btest(Value, 0x40)
			IntensifyGreen = bit32.btest(Value, 0x20)
		end

		if RenderingEnabled ~= (BackgroundEnabled or SpritesEnabled) then
			NeedStateUpdate = true
		end

		UpdateMinimumDrawCycles()
		UpdateGrayscaleAndIntensifyBits()
	end

	function Ppu.GetDotsUntilA12Rises(Rises: number): number
		if NeedStateUpdate then
			-- A delayed register effect or $2007 access may move the bus at any dot
			return (Rises - 1) * MinimumDotsBetweenA12Rises + 1
		end

		-- OAM and the setup stay as they are until the CPU's next access, and each line's fetches end with
		-- OAMADDR at 0: the lines after the current visible one evaluate as listed, unless rendering came on too
		-- late on this line to reset OAMADDR, or to empty a full secondary OAM
		const EvaluatesAsListed = Scanline >= 0 and Scanline < 239 and (Cycle < 320 or SpriteRamAddress == 0) and (Cycle < 339 or SecondaryOamAddress < 0x20)
		const LineRisesBefore = if LargeSprites and RenderingEnabled and PrevRenderingEnabled and EvaluatesAsListed then LineSprites.GetRisesBefore(BackgroundPatternAddress ~= 0) else nil
		-- A fetch on its way keeps its pattern table after a $2000 write; dot 0 puts TileAddress * 16 on the bus
		const IsTileHigh = bit32.btest(TileAddress, if Cycle < 337 then 0x1000 else 0x100)

		return ForecastA12Rises(Rises, RenderingEnabled, BackgroundPatternAddress ~= 0, SpritePatternAddress ~= 0, LargeSprites, IsTileHigh, LineRisesBefore, bit32.btest(PpuBusAddress, 0x1000), Scanline, Cycle, VblankEnd)
	end

	-- Dot distance from the current position to the next dot that changes CPU-visible state: (-1, 1) clears
	-- the NMI flag, (240, 0) ends the frame, (241, 0) polls input, (NmiScanline, 1) raises vblank/NMI.
	-- One dot is subtracted to cover the odd-frame dot skip; an early sync is harmless.
	const function GetDotsToNextEvent(): number
		const Position = (Scanline + 1) * 341 + Cycle
		local Nearest = (VblankEnd + 2) * 341 + EventPositions[1] - Position

		for _, Event in EventPositions do
			if Event > Position then
				Nearest = Event - Position

				break
			end
		end

		if MapperDotsUntilIrq then
			Nearest = math.min(Nearest, MapperDotsUntilIrq(NeedStateUpdate) + 1)
		end

		return math.max(Nearest - 1, 1)
	end

	const function GetNextSync(): number
		if Env.EverySync then
			return -math.huge
		end

		return MasterClock + GetDotsToNextEvent() * MasterClockDivider
	end

	const function Run(RunTo: number): number
		-- Dots at MasterClock, MasterClock + divider, ... are due while their clock + divider <= RunTo
		const Due = (RunTo - MasterClock) // MasterClockDivider

		if Due > 0 then
			RunBaseClock = MasterClock
			CurrentDot = 0
			RunDotCount = Due
			VramEpoch += 1
			MasterClock += Due * MasterClockDivider
			if NsfMode then
				RunNsfDots(Due)
			else
				RunDots(Due)
			end
		end

		return GetNextSync()
	end

	function Ppu.ReadRegister(Address: number): number
		local OpenBusMask = 0xFF
		local Value = 0
		const Register = Address % 0x8

		if Register == 2 then
			WriteToggle = false
			Value = bit32.bor(if SpriteOverflow then 0x20 else 0, if Sprite0Hit then 0x40 else 0, if VerticalBlank then 0x80 else 0)

			VerticalBlank = false
			ClearNmiFlag()

			if Scanline == NmiScanline and Cycle == 0 then
				-- Reading one dot before vblank reads it clear and suppresses the flag and NMI for the frame
				PreventVblFlag = true
			end

			OpenBusMask = 0x1F

			if PpuModel == 6 or PpuModel == 9 then
				OpenBusMask = 0
				Value = bit32.bor(Value, 0x1B)
			elseif PpuModel == 7 then
				OpenBusMask = 0
				Value = bit32.bor(Value, 0x3D)
			elseif PpuModel == 8 then
				OpenBusMask = 0
				Value = bit32.bor(Value, 0x1C)
			elseif PpuModel == 10 then
				OpenBusMask = 0
			end
		elseif Register == 4 then
			if Scanline <= 239 and RenderingEnabled then
				if (Cycle >= 257 and Cycle <= 340) or Cycle == 0 then
					OamCopyBuffer = buffer.readu8(SecondarySpriteRam, SecondaryOamAddress % 0x20)
				end
				-- The value the PPU is using for sprite evaluation/rendering
				Value = OamCopyBuffer
			else
				Value = buffer.readu8(SpriteRam, SpriteRamAddress)
			end

			OpenBusMask = 0
		elseif Register == 7 then
			if IgnoreVramRead ~= 0 then
				-- A second $2007 read on the next CPU cycle is ignored (open bus)
				OpenBusMask = 0xFF
			else
				Value = MemoryReadBuffer
				-- The read buffer updates 2 dots after the CPU read ends
				DataReadStateMachine = 5

				if PpuBusAddress % 0x4000 >= 0x3F00 then
					Value = bit32.bor(bit32.band(ReadPaletteRam(PpuBusAddress), PaletteRamMask), bit32.band(OpenBus.Get(), 0xC0))
					OpenBusMask = 0xC0
				else
					OpenBusMask = 0
				end

				IgnoreVramRead = 6
				NeedStateUpdate = true
			end
		end

		return OpenBus.Apply(OpenBusMask, Value, FrameCount)
	end

	function Ppu.WriteRegister(Address: number, Value: number)
		if Address == 0x4014 then
			Env.RunDmaTransfer(Value)

			return
		end

		OpenBus.Drive(Value, FrameCount)

		const Register = Address % 0x8

		if Register == 0 then
			if Is2C05 then
				SetMaskRegister(Value)
			else
				SetControlRegister(Value)
			end
		elseif Register == 1 then
			if Is2C05 then
				SetControlRegister(Value)
			else
				SetMaskRegister(Value)
			end
		elseif Register == 3 then
			SpriteRamAddress = Value
		elseif Register == 4 then
			if Scanline >= 240 or not RenderingEnabled then
				-- Byte 2 of each sprite has 3 unimplemented bits
				const Byte = if SpriteRamAddress % 0x4 == 0x02 then bit32.band(Value, 0xE3) else Value

				if buffer.readu8(SpriteRam, SpriteRamAddress) ~= Byte then
					buffer.writeu8(SpriteRam, SpriteRamAddress, Byte)
					LineSprites.Invalidate()
				end

				if IsNtsc or Scanline < PalSpriteEvalScanline or (bit32.btest(Cycle, 1) and Cycle ~= 339) then
					SpriteRamAddress = (SpriteRamAddress + 1) % 0x100
				end
			else
				-- Writes during rendering only bump the high 6 bits of OAMADDR
				SpriteRamAddress = bit32.band(SpriteRamAddress + 4, 0xFC)
			end
		elseif Register == 5 then
			if WriteToggle then
				TmpVideoRamAddress = bit32.bor(bit32.band(TmpVideoRamAddress, 0x8C1F), bit32.lshift(bit32.band(Value, 0xF8), 2), bit32.lshift(Value % 0x8, 12))
			else
				XScroll = Value % 0x8
				TmpVideoRamAddress = bit32.bor(bit32.band(TmpVideoRamAddress, 0xFFE0), bit32.rshift(Value, 3))
			end

			WriteToggle = not WriteToggle
		elseif Register == 6 then
			if WriteToggle then
				TmpVideoRamAddress = bit32.bor(bit32.band(TmpVideoRamAddress, 0xFF00), Value)
				-- v is updated 3 dots later
				NeedStateUpdate = true
				UpdateVramAddressDelay = 3
				UpdateVramAddress = TmpVideoRamAddress
			else
				TmpVideoRamAddress = bit32.bor(TmpVideoRamAddress % 0x100, bit32.lshift(Value % 0x40, 8))
			end

			WriteToggle = not WriteToggle
		elseif Register == 7 then
			-- The VRAM write happens 2 dots after the CPU write ends
			DataWriteStateMachine = 5
			DataWriteLatch = Value
			NeedStateUpdate = true
		end
	end

	function Ppu.WriteOamRun(Source: buffer, Offset: number, Count: number): boolean
		const InVblank = Scanline >= 240
		const RenderingOff = not RenderingEnabled and not PrevRenderingEnabled and not NeedStateUpdate

		-- PAL steps OAMADDR by itself during vblank
		if not IsNtsc or (not InVblank and not RenderingOff) then
			return false
		end

		local IsChanged = false

		for Index = Offset, Offset + Count - 1 do
			-- Byte 2 of each sprite has 3 unimplemented bits
			const Value = buffer.readu8(Source, Index)
			const Byte = if SpriteRamAddress % 4 == 2 then bit32.band(Value, 0xE3) else Value

			if buffer.readu8(SpriteRam, SpriteRamAddress) ~= Byte then
				buffer.writeu8(SpriteRam, SpriteRamAddress, Byte)
				IsChanged = true
			end

			SpriteRamAddress = (SpriteRamAddress + 1) % 0x100
		end

		if IsChanged then
			LineSprites.Invalidate()
		end

		OpenBus.Drive(buffer.readu8(Source, Offset + Count - 1), FrameCount)

		return true
	end

	-- Region timing (MesenCE's UpdateTimings without overclocking)
	const function UpdateTimings(Region: string)
		if Region == "Pal" then
			NmiScanline = 241
			VblankEnd = 310
			MasterClockDivider = 5
		elseif Region == "Dendy" then
			NmiScanline = 291
			VblankEnd = 310
			MasterClockDivider = 5
		else
			NmiScanline = 241
			VblankEnd = 260
			MasterClockDivider = 4
		end

		PalSpriteEvalScanline = NmiScanline + 24

		-- Frame positions ((Scanline + 1) * 341 + Cycle) of the CPU-visible events
		-- In position order
		EventPositions[1] = 1
		EventPositions[2] = 241 * 341
		EventPositions[3] = 242 * 341
		EventPositions[4] = (NmiScanline + 1) * 341 + 1
	end

	const function Reset(SoftReset: boolean)
		MasterClock = 0
		PreventVblFlag = false
		NeedStateUpdate = false
		PrevRenderingEnabled = false
		RenderingEnabled = false
		IgnoreVramRead = 0
		OpenBus.Reset()
		TmpVideoRamAddress = 0
		HighBitShift = 0
		LowBitShift = 0
		SpriteRamAddress = 0
		XScroll = 0
		WriteToggle = false

		VerticalWrite = false
		SpritePatternAddress = 0
		BackgroundPatternAddress = 0
		LargeSprites = false
		NmiOnVerticalBlank = false
		Grayscale = false
		BackgroundMask = false
		SpriteMask = false
		BackgroundEnabled = false
		SpritesEnabled = false
		IntensifyRed = false
		IntensifyGreen = false
		IntensifyBlue = false

		-- NsfPpu always does a full reset
		if not SoftReset or NsfMode then
			-- The VBL flag is random at power on and unchanged by reset (random power-on state is disabled)
			SpriteOverflow = false
			Sprite0Hit = false
			VerticalBlank = false
		end

		TileAddress = 0
		TileLow = 0
		TileHigh = 0
		TilePaletteOffset = 0
		CurrentTilePalette = 0
		PreviousTilePalette = 0

		PpuBusAddress = 0
		IntensifyColorBits = 0
		PaletteRamMask = 0x3F
		LastUpdatedPixel = -1
		OamCopyBuffer = 0
		SpriteInRange = false
		Sprite0Added = false
		OamCopyDone = false

		for Slot = 0, 63 do
			SpriteTileLow[Slot] = 0
			SpriteTileHigh[Slot] = 0
			SpriteTileX[Slot] = 0
			SpriteTilePalette[Slot] = 0
			SpriteTilePriority[Slot] = false
		end

		SpriteCount = 0
		SecondaryOamAddress = 0
		Sprite0Visible = false
		SpriteIndex = 0
		LoadedSprites = 8
		EvaluatedSprites = 8

		-- The first dot executed is scanline 0, dot 0... after the pre-render line's last dot
		Scanline = -1
		Cycle = 340
		FrameCount = 1
		MemoryReadBuffer = 0
		OverflowBugCounter = 0
		UpdateVramAddressDelay = 0
		UpdateVramAddress = 0

		UpdateMinimumDrawCycles()
	end

	function Ppu.GetFrameCount(): number
		return FrameCount
	end

	function Ppu.GetScreenBuffer(): buffer
		return CompletedBuffer
	end

	function Ppu.GetPosition(): (number, number)
		return Scanline, Cycle
	end

	-- Whether the frame being rendered is drawn: undrawn frames keep every other effect of rendering
	-- (sprite 0 hits, mapper bus activity, timing) but write no pixels, leaving the screen buffer stale
	function Ppu.SetDrawing(Enabled: boolean)
		DrawPixels = Enabled
	end

	function Ppu.IsVerticalBlankSet(): boolean
		return VerticalBlank
	end

	function Ppu.GetFrameCycle(): number
		return (Scanline + 1) * 341 + Cycle
	end

	-- The run-to point (clock + divider) of the dot being executed, for placing bus changes in CPU time
	function Ppu.GetBusDotRunTo(): number
		return RunBaseClock + CurrentDot * MasterClockDivider
	end

	const LightTable = Palette.BuildLightTable(PpuModel)

	-- MesenCE's Zapper::StaticIsLightFound (detection radius 0): a light pixel drawn at most 20 scanlines
	-- ago, judged by its palette index under the current grayscale bit
	function Ppu.DetectLight(X: number, Y: number): boolean
		if Scanline >= Y and Scanline - Y <= 20 and (Scanline ~= Y or Cycle > X) then
			const Pixel = buffer.readu16(CurrentBuffer, (bit32.lshift(Y, 8) + X) * 2)
			return LightTable[bit32.band(Pixel, PaletteRamMask, 0x3F)]
		end
		return false
	end

	--[[
		Save state. Saved: every register, latch, counter, delayed update, sprite evaluation and shifter state,
		background shifters, open bus and its decay stamps, OAM, secondary OAM, palette RAM, the clock, and both
		screen buffers (the one being drawn first). Nametable RAM lives in the cartridge. Not saved: what the
		construction options derive (region timings, event positions, models, tables), DrawPixels (set by the
		console each frame), the minimum draw cycles (rebuilt from the mask bits), the palette color caches
		(rebuilt on the next background run) and the scratch of RenderVisibleDots and RunSpanSprites.
	]]
	function Ppu.Serialize(Writer: SaveState.Writer)
		const Write = Writer.Write

		Writer.WriteBlock(SpriteRam, 0, 0x100)
		Writer.WriteBlock(SecondarySpriteRam, 0, 0x20)
		Writer.WriteBlock(SpriteEntry, 0, 4)
		Writer.WriteBlock(PaletteRam, 0, 0x20)
		Writer.WriteBlock(CurrentBuffer, 0, buffer.len(CurrentBuffer))
		Writer.WriteBlock(if CurrentBuffer == OutputBuffers[1] then OutputBuffers[2] else OutputBuffers[1], 0, buffer.len(CurrentBuffer))
		Write(if CompletedBuffer == CurrentBuffer then 1 else 0)

		Write(TrailingPosition1)
		Write(TrailingValue1)
		Write(TrailingPosition2)
		Write(TrailingValue2)

		for Slot = 0, 63 do
			Write(SpriteTileLow[Slot])
			Write(SpriteTileHigh[Slot])
			Write(SpriteTileX[Slot])
			Write(SpriteTilePalette[Slot])
			Write(if SpriteTilePriority[Slot] then 1 else 0)
		end

		for Index = 0, 8 do
			Write(SpriteShifterList[Index])
		end

		OpenBus.Serialize(Write)
		Write(LastHookA12)
		Write(MasterClock)
		Write(Cycle)
		Write(Scanline)
		Write(FrameCount)
		Write(CurrentDot)
		Write(RunBaseClock)

		Write(VideoRamAddress)
		Write(TmpVideoRamAddress)
		Write(XScroll)
		Write(if WriteToggle then 1 else 0)
		Write(HighBitShift)
		Write(LowBitShift)
		Write(SpriteRamAddress)
		Write(PpuBusAddress)
		Write(MemoryReadBuffer)

		Write(if VerticalWrite then 1 else 0)
		Write(SpritePatternAddress)
		Write(BackgroundPatternAddress)
		Write(if LargeSprites then 1 else 0)
		Write(if NmiOnVerticalBlank then 1 else 0)

		Write(if Grayscale then 1 else 0)
		Write(if BackgroundMask then 1 else 0)
		Write(if SpriteMask then 1 else 0)
		Write(if BackgroundEnabled then 1 else 0)
		Write(if SpritesEnabled then 1 else 0)
		Write(if IntensifyRed then 1 else 0)
		Write(if IntensifyGreen then 1 else 0)
		Write(if IntensifyBlue then 1 else 0)

		Write(if SpriteOverflow then 1 else 0)
		Write(if Sprite0Hit then 1 else 0)
		Write(if VerticalBlank then 1 else 0)

		Write(if RenderingEnabled then 1 else 0)
		Write(if PrevRenderingEnabled then 1 else 0)
		Write(if NeedStateUpdate then 1 else 0)
		Write(if PreventVblFlag then 1 else 0)
		Write(PaletteRamMask)
		Write(IntensifyColorBits)
		Write(LastUpdatedPixel)

		Write(TileAddress)
		Write(TileLow)
		Write(TileHigh)
		Write(TilePaletteOffset)
		Write(CurrentTilePalette)
		Write(PreviousTilePalette)

		Write(if Sprite0Visible then 1 else 0)
		Write(if Sprite0Added then 1 else 0)
		Write(SpriteCount)
		Write(SpriteIndex)
		Write(SecondaryOamAddress)
		Write(OamCopyBuffer)
		Write(if SpriteInRange then 1 else 0)
		Write(if OamCopyDone then 1 else 0)
		Write(OverflowBugCounter)

		Write(NextSpriteShifter)
		Write(NextSpriteShifterCycle)
		Write(ActiveSpriteShifters)
		Write(CountingSpriteShifters)
		Write(ExpiredSpriteShifters)
		Write(DotSkipped)
		Write(if ProcessSprites then 1 else 0)

		Write(UpdateVramAddressDelay)
		Write(UpdateVramAddress)
		Write(IgnoreVramRead)
		Write(if NeedVideoRamIncrement then 1 else 0)
		Write(DataReadStateMachine)
		Write(DataWriteStateMachine)
		Write(DataWriteLatch)
	end

	function Ppu.Deserialize(Reader: SaveState.Reader)
		const Read = Reader.Read

		Reader.ReadBlock(SpriteRam, 0, 0x100)
		Reader.ReadBlock(SecondarySpriteRam, 0, 0x20)
		Reader.ReadBlock(SpriteEntry, 0, 4)
		Reader.ReadBlock(PaletteRam, 0, 0x20)
		Reader.ReadBlock(CurrentBuffer, 0, buffer.len(CurrentBuffer))

		const OtherBuffer = if CurrentBuffer == OutputBuffers[1] then OutputBuffers[2] else OutputBuffers[1]
		Reader.ReadBlock(OtherBuffer, 0, buffer.len(OtherBuffer))
		CompletedBuffer = if Read() ~= 0 then CurrentBuffer else OtherBuffer
		LineSprites.Invalidate()
		LoadedSprites = 8
		EvaluatedSprites = 8

		TrailingPosition1 = Read()
		TrailingValue1 = Read()
		TrailingPosition2 = Read()
		TrailingValue2 = Read()

		for Slot = 0, 63 do
			SpriteTileLow[Slot] = Read()
			SpriteTileHigh[Slot] = Read()
			SpriteTileX[Slot] = Read()
			SpriteTilePalette[Slot] = Read()
			SpriteTilePriority[Slot] = Read() ~= 0
		end

		for Index = 0, 8 do
			SpriteShifterList[Index] = Read()
		end

		OpenBus.Deserialize(Read)
		LastHookA12 = Read()
		MasterClock = Read()
		Cycle = Read()
		Scanline = Read()
		FrameCount = Read()
		CurrentDot = Read()
		RunBaseClock = Read()

		VideoRamAddress = Read()
		TmpVideoRamAddress = Read()
		XScroll = Read()
		WriteToggle = Read() ~= 0
		HighBitShift = Read()
		LowBitShift = Read()
		SpriteRamAddress = Read()
		PpuBusAddress = Read()
		MemoryReadBuffer = Read()

		VerticalWrite = Read() ~= 0
		SpritePatternAddress = Read()
		BackgroundPatternAddress = Read()
		LargeSprites = Read() ~= 0
		NmiOnVerticalBlank = Read() ~= 0

		Grayscale = Read() ~= 0
		BackgroundMask = Read() ~= 0
		SpriteMask = Read() ~= 0
		BackgroundEnabled = Read() ~= 0
		SpritesEnabled = Read() ~= 0
		IntensifyRed = Read() ~= 0
		IntensifyGreen = Read() ~= 0
		IntensifyBlue = Read() ~= 0

		SpriteOverflow = Read() ~= 0
		Sprite0Hit = Read() ~= 0
		VerticalBlank = Read() ~= 0

		RenderingEnabled = Read() ~= 0
		PrevRenderingEnabled = Read() ~= 0
		NeedStateUpdate = Read() ~= 0
		PreventVblFlag = Read() ~= 0
		PaletteRamMask = Read()
		IntensifyColorBits = Read()
		LastUpdatedPixel = Read()

		TileAddress = Read()
		TileLow = Read()
		TileHigh = Read()
		TilePaletteOffset = Read()
		CurrentTilePalette = Read()
		PreviousTilePalette = Read()

		Sprite0Visible = Read() ~= 0
		Sprite0Added = Read() ~= 0
		SpriteCount = Read()
		SpriteIndex = Read()
		SecondaryOamAddress = Read()
		OamCopyBuffer = Read()
		SpriteInRange = Read() ~= 0
		OamCopyDone = Read() ~= 0
		OverflowBugCounter = Read()

		NextSpriteShifter = Read()
		NextSpriteShifterCycle = Read()
		ActiveSpriteShifters = Read()
		CountingSpriteShifters = Read()
		ExpiredSpriteShifters = Read()
		DotSkipped = Read()
		ProcessSprites = Read() ~= 0

		UpdateVramAddressDelay = Read()
		UpdateVramAddress = Read()
		IgnoreVramRead = Read()
		NeedVideoRamIncrement = Read() ~= 0
		DataReadStateMachine = Read()
		DataWriteStateMachine = Read()
		DataWriteLatch = Read()

		-- Invalidates the color caches: they rebuild from the loaded palette RAM and bits
		PaletteVersion += 1
		UpdateMinimumDrawCycles()
	end

	-- v is not cleared on reset but is 0 at power on
	VideoRamAddress = 0
	UpdateTimings(Env.Region)
	Reset(false)

	Ppu.Run = Run
	Ppu.GetNextSync = GetNextSync
	Ppu.UpdateTimings = UpdateTimings
	Ppu.Reset = Reset

	return Ppu
end

return NewPpu
