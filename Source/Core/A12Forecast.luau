--!optimize 2
--!native

--[[
	When the PPU's A12 line can next rise after staying low for 3 CPU cycles (the MMC3 filter: lows of 4 dots
	between fetches never pass it), as a lower bound in dots. Between CPU accesses to the PPU, which recompute
	it, rendering fetches follow the current setup, so the possible rises are counted per line window.
]]

-- Scratch of one GetDotsUntilA12Rises call
local A12Remaining = 0
local A12Position = 0
local A12SpriteCount = 0
local A12PrefetchCount = 0

-- Distance from A12Position to the first dot of a window (absolute positions Start..End) that can hold
-- Count filtered A12 rises, once the window holds the last of A12Remaining; 0 otherwise
const function CountA12Window(Start: number, End: number, Count: number): number
	if Count == 0 or End <= A12Position then
		return 0
	end

	A12Remaining -= Count

	if A12Remaining > 0 then
		return 0
	end

	return math.max(Start - A12Position, 1)
end

-- The windows of one rendering line starting at position LineBase: an early window (first background
-- pattern fetch after a long low A12), the sprite pattern fetches and the first prefetch pattern fetch
const function CountA12Line(LineBase: number, EarlyEnd: number, EarlyCount: number): number
	local Found = CountA12Window(LineBase, LineBase + EarlyEnd, EarlyCount)

	if Found == 0 then
		Found = CountA12Window(LineBase + 261, LineBase + 317, A12SpriteCount)
	end

	if Found == 0 then
		Found = CountA12Window(LineBase + 325, LineBase + 325, A12PrefetchCount)
	end

	return Found
end

-- Lower bound on dots until A12 rises Rises times, for a PPU at (Scanline, Cycle) with no register effect
-- pending. BackgroundHigh and SpritesHigh: the pattern table at $1000 is selected (8x16 sprites pick their
-- own); TileHigh: the background tile being fetched is still from the table at $1000; BusHigh: A12 is high
-- now. LineRisesBefore: the known rises of the visible lines after the current one (see
-- LineSprites.GetRisesBefore); without it every line with 8x16 sprites may have as many as fit.
const function GetDotsUntilA12Rises(
	Rises: number,
	RenderingEnabled: boolean,
	BackgroundHigh: boolean,
	SpritesHigh: boolean,
	LargeSprites: boolean,
	TileHigh: boolean,
	LineRisesBefore: buffer?,
	BusHigh: boolean,
	Scanline: number,
	Cycle: number,
	VblankEnd: number
): number
	A12SpriteCount = 0
	A12PrefetchCount = 0

	local EarlyCount = 0
	local Remaining = Rises

	if RenderingEnabled then
		if LargeSprites then
			-- Sprites pick their table per tile: a counted rise needs a low slot before it
			A12SpriteCount = 4
			A12PrefetchCount = if BackgroundHigh then 1 else 0
		elseif SpritesHigh then
			A12SpriteCount = if BackgroundHigh then 0 else 1
		else
			A12PrefetchCount = if BackgroundHigh then 1 else 0
		end
		-- On the pre-render line (after vblank) and line 0 (after a skipped dot 0 bus update) the first
		-- background pattern fetch can follow a long low
		EarlyCount = if BackgroundHigh then 1 else 0

		-- With A12 low now (e.g. the pattern tables just moved to $1000), the line's next pattern fetch
		-- from $1000 (from dot 337 on, the next line's dot 0) can be a counted rise
		const InBackgroundFetches = Cycle < 256 or Cycle >= 320
		if
			not BusHigh
			and Scanline < 240
			and (((BackgroundHigh or TileHigh) and InBackgroundFetches) or ((LargeSprites or SpritesHigh) and Cycle >= 256 and Cycle < 320))
		then
			if Remaining == 1 then
				return 1
			end
			Remaining -= 1
		end
	end

	const PerLine = A12SpriteCount + A12PrefetchCount
	const FirstLineDot = if A12SpriteCount > 0 then 261 else 325
	const FrameDots = (VblankEnd + 2) * 341

	A12Remaining = Remaining
	A12Position = (Scanline + 1) * 341 + Cycle

	local FrameBase = 0
	local Line = Scanline

	if Line > 240 then
		FrameBase = FrameDots
		Line = -1
	end

	-- Two frames cover any MMC3 count while rendering; past them the bound is the end of the second
	for _ = 1, 2 do
		local Found = 0

		if Line <= -1 then
			Found = CountA12Line(FrameBase, 8, EarlyCount)
			Line = 0
		end

		if Found == 0 and Line <= 0 then
			Found = CountA12Line(FrameBase + 341, 5, EarlyCount)
			Line = 1
		end

		if Found == 0 and Line <= 239 then
			-- The current line (windows may have passed), then whole lines in closed form
			Found = CountA12Line(FrameBase + (Line + 1) * 341, 0, 0)

			if Found == 0 and LineRisesBefore and FrameBase == 0 then
				const Passed = buffer.readu16(LineRisesBefore, (Line + 1) * 2)
				const Wanted = Passed + A12Remaining
				const Last = buffer.readu16(LineRisesBefore, 240 * 2)

				if Last >= Wanted then
					-- The first line at whose end the wanted rises have happened
					local Low = Line + 1
					local High = 239

					while Low < High do
						const Middle = (Low + High) // 2

						if buffer.readu16(LineRisesBefore, (Middle + 1) * 2) >= Wanted then
							High = Middle
						else
							Low = Middle + 1
						end
					end

					Found = (Low + 1) * 341 + FirstLineDot - A12Position
				else
					A12Remaining = Wanted - Last
				end
			elseif Found == 0 and PerLine > 0 and Line < 239 then
				const Lines = 239 - Line

				if Lines * PerLine >= A12Remaining then
					const Target = Line + (A12Remaining + PerLine - 1) // PerLine

					Found = FrameBase + (Target + 1) * 341 + FirstLineDot - A12Position
				else
					A12Remaining -= Lines * PerLine
				end
			end

			Line = 240
		end

		if Found == 0 then
			-- At the start of line 240 the bus goes back to v
			Found = CountA12Window(FrameBase + 241 * 341, FrameBase + 241 * 341 + 1, 1)
		end

		if Found ~= 0 then
			-- Up to two odd-frame dot skips make the distance shorter
			return math.max(Found - 2, 1)
		end

		FrameBase += FrameDots
		Line = -1
	end

	return math.max(FrameBase - A12Position - 2, 1)
end

return GetDotsUntilA12Rises
