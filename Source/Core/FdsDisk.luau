--!optimize 2

--[[
	Famicom Disk System images, a port of MesenCE's FdsLoader: splits a .fds/.qd file into disk sides and
	turns each side into the bit stream the drive reads (the leading gap, a $80 mark before each block, fake
	CRC bytes after it unless the QD file has real ones, and the gap between blocks), and back into a file.
]]

const FdsSideCapacity = 65500
const QdSideCapacity = 65536

-- 28300 and 976 bits of gap
const LeadingGap = 28300 // 8
const BlockGap = 976 // 8

export type Disk = {
	-- The sides as the drive reads them (mutable: the drive writes to them)
	Sides: { buffer },
	-- The 56 bytes after each side's first byte (the disk info block)
	Headers: { buffer },
	UseQdFormat: boolean,
	-- The file starts with the 16-byte "FDS\x1A" header
	HasHeader: boolean,
}

-- MesenCE's AddGaps for the side at Offset of File (Capacity bytes, already padded)
const function AddGaps(File: buffer, Offset: number, Capacity: number, UseQdFormat: boolean): buffer
	const Bytes: { number } = table.create(Capacity + LeadingGap)
	for _ = 1, LeadingGap do
		table.insert(Bytes, 0)
	end

	const function Read(Index: number): number
		if Index >= 0 and Index < Capacity then
			return buffer.readu8(File, Offset + Index)
		end
		return 0
	end

	const function Append(First: number, Last: number)
		for Index = First, Last - 1 do
			table.insert(Bytes, buffer.readu8(File, Offset + Index))
		end
	end

	local Position = 0
	while Position < Capacity do
		const BlockType = Read(Position)
		local BlockLength: number
		if BlockType == 1 then
			-- Disk header
			BlockLength = 56
		elseif BlockType == 2 then
			-- File count
			BlockLength = 2
		elseif BlockType == 3 then
			-- File header
			BlockLength = 16
		elseif BlockType == 4 then
			-- File data, its size from the file header before it
			BlockLength = if UseQdFormat then 1 + Read(Position - 5) + Read(Position - 4) * 0x100 else 1 + Read(Position - 3) + Read(Position - 2) * 0x100
		else
			-- Unexpected data: the rest of the side as-is
			table.insert(Bytes, 0x80)
			Append(Position, Capacity)
			break
		end

		if UseQdFormat then
			-- CRC values from the QD file
			BlockLength += 2
		end
		if Position + BlockLength >= Capacity then
			break
		end

		table.insert(Bytes, 0x80)
		Append(Position, Position + BlockLength)
		if not UseQdFormat then
			-- Fake CRC value
			table.insert(Bytes, 0x4D)
			table.insert(Bytes, 0x62)
		end
		for _ = 1, BlockGap do
			table.insert(Bytes, 0)
		end
		Position += BlockLength
	end

	-- At least a full side
	const Side = buffer.create(math.max(#Bytes, Capacity))
	for Index, Byte in Bytes do
		buffer.writeu8(Side, Index - 1, Byte)
	end
	return Side
end

-- MesenCE's LoadDiskData; File starts with "FDS\x1A" (16-byte header) or is a headerless image
const function Load(File: buffer, UseQdFormat: boolean): Disk
	const Capacity = if UseQdFormat then QdSideCapacity else FdsSideCapacity
	const HasHeader = buffer.len(File) >= 4 and buffer.readstring(File, 0, 4) == "FDS\x1A"
	const SideCount = if HasHeader then buffer.readu8(File, 4) else buffer.len(File) // Capacity
	const DataOffset = if HasHeader then 16 else 0

	-- The image resized to exactly SideCount sides (zero padded)
	const Padded = buffer.create(DataOffset + SideCount * Capacity)
	buffer.copy(Padded, 0, File, 0, math.min(buffer.len(File), buffer.len(Padded)))

	const Sides: { buffer } = {}
	const Headers: { buffer } = {}
	for Side = 0, SideCount - 1 do
		const Offset = DataOffset + Side * Capacity
		const Header = buffer.create(56)
		buffer.copy(Header, 0, Padded, Offset + 1, 56)
		table.insert(Headers, Header)
		table.insert(Sides, AddGaps(Padded, Offset, Capacity, UseQdFormat))
	end

	return {
		Sides = Sides,
		Headers = Headers,
		UseQdFormat = UseQdFormat,
		HasHeader = HasHeader,
	}
end

-- MesenCE's RebuildFdsFile: the file the sides came from, with the changes the drive wrote (the gaps and
-- fake CRCs dropped, each side padded or cut to its capacity)
const function Rebuild(Disk: Disk): buffer
	const Capacity = if Disk.UseQdFormat then QdSideCapacity else FdsSideCapacity
	const HeaderSize = if Disk.HasHeader then 16 else 0
	const File = buffer.create(HeaderSize + #Disk.Sides * Capacity)

	if Disk.HasHeader then
		buffer.writestring(File, 0, "FDS\x1A")
		buffer.writeu8(File, 4, #Disk.Sides)
	end

	for SideNumber, Side in Disk.Sides do
		const SideStart = HeaderSize + (SideNumber - 1) * Capacity
		const SideEnd = SideStart + Capacity
		const SideLength = buffer.len(Side)
		local Position = SideStart
		local Index = 0
		local InGap = true
		local FileSize = 0

		while Index < SideLength do
			if InGap then
				if buffer.readu8(Side, Index) == 0x80 then
					InGap = false
				end
				Index += 1
				continue
			end

			local BlockLength = 1
			const BlockType = buffer.readu8(Side, Index)

			if BlockType == 1 then
				-- Disk header
				BlockLength = 56
			elseif BlockType == 2 then
				-- File count
				BlockLength = 2
			elseif BlockType == 3 then
				-- File header, with the size of the file data after it
				BlockLength = 16
				FileSize = if Index + 14 < SideLength then buffer.readu8(Side, Index + 13) + buffer.readu8(Side, Index + 14) * 0x100 else 0
			elseif BlockType == 4 then
				BlockLength = 1 + FileSize
			else
				-- Unexpected data: the rest of the side as-is
				buffer.copy(File, Position, Side, Index, math.min(SideLength - Index, SideEnd - Position))
				break
			end

			if Disk.UseQdFormat then
				-- The block has its CRC
				BlockLength += 2
			end
			if Index + BlockLength >= Capacity then
				break
			end

			buffer.copy(File, Position, Side, Index, BlockLength)
			Position += BlockLength
			Index += BlockLength

			if not Disk.UseQdFormat then
				-- Skip the fake CRC
				Index += 2
			end
			InGap = true
		end
	end

	return File
end

return {
	Load = Load,
	Rebuild = Rebuild,
}
