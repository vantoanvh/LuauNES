--!optimize 2
--!native

--[[
	The sprites on each visible line (the first 8, as OAM offsets in OAM order), listed when a line asks after
	OAM or the sprite size changed, and the filtered A12 rises their pattern fetches cause.
]]

export type LineSprites = {
	-- Line * 8 + Index holds the OAM offset of the line's sprite Index
	Offsets: buffer,
	-- How many sprites a line lists (8: 8 or more are on it)
	GetCount: (Line: number, LargeSprites: boolean) -> number,
	-- For 8x16 sprites: how many times A12 rises after a whole low fetch group or longer in the sprite and
	-- prefetch fetches of visible lines 0 to Line - 1, as a uint16 at Line * 2 (Line up to 240)
	GetRisesBefore: (BackgroundHigh: boolean) -> buffer,
	-- OAM changed
	Invalidate: () -> (),
}

const function New(SpriteRam: buffer): LineSprites
	const Offsets = buffer.create(240 * 8)
	const Counts = buffer.create(240)
	const RisesBefore = buffer.create(241 * 2)
	local IsCurrent = false
	local ListedLarge = false
	local AreRisesCurrent = false
	local RisesBackgroundHigh = false

	const function Build(LargeSprites: boolean)
		const SpriteHeight = if LargeSprites then 16 else 8

		IsCurrent = true
		ListedLarge = LargeSprites
		buffer.fill(Counts, 0, 0)

		for Offset = 0, 252, 4 do
			const SpriteY = buffer.readu8(SpriteRam, Offset)

			if SpriteY >= 240 then
				continue
			end

			for Line = SpriteY, math.min(SpriteY + SpriteHeight - 1, 239) do
				const Count = buffer.readu8(Counts, Line)

				if Count < 8 then
					buffer.writeu8(Offsets, Line * 8 + Count, Offset)
					buffer.writeu8(Counts, Line, Count + 1)
				end
			end
		end
	end

	const function GetCount(Line: number, LargeSprites: boolean): number
		if not IsCurrent or ListedLarge ~= LargeSprites then
			Build(LargeSprites)
		end

		return buffer.readu8(Counts, Line)
	end

	const function Invalidate()
		IsCurrent = false
		AreRisesCurrent = false
	end

	const function GetRisesBefore(BackgroundHigh: boolean): buffer
		if AreRisesCurrent and RisesBackgroundHigh == BackgroundHigh then
			return RisesBefore
		end

		AreRisesCurrent = true
		RisesBackgroundHigh = BackgroundHigh

		local Rises = 0

		for Line = 0, 239 do
			const Count = GetCount(Line, true)
			local IsHigh = BackgroundHigh

			-- An 8x16 sprite's pattern table is bit 0 of its tile; empty slots fetch tile $FF
			for Index = 0, Count - 1 do
				const IsSlotHigh = bit32.btest(buffer.readu8(SpriteRam, buffer.readu8(Offsets, Line * 8 + Index) + 1), 1)

				if IsSlotHigh and not IsHigh then
					Rises += 1
				end

				IsHigh = IsSlotHigh
			end

			if not IsHigh and (Count < 8 or BackgroundHigh) then
				Rises += 1
			end

			buffer.writeu16(RisesBefore, Line * 2 + 2, Rises)
		end

		return RisesBefore
	end

	return {
		Offsets = Offsets,
		GetCount = GetCount,
		GetRisesBefore = GetRisesBefore,
		Invalidate = Invalidate,
	}
end

return New
