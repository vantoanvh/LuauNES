--!optimize 2

--[[
	Builds synthetic NSF and NSFe files for differential checks of the NSF player (mapper 65534) against
	MesenCE; there are no NSF test files.

	Every 4 KB PRG page holds the same block, assembled for $F000, so any bank mapping keeps the code in
	place: $x000-$x0FF page id and filler bytes (read back through the banks), $x100-$x1FF scratch for
	writes into PRG (FDS NSFs map $6000-$DFFF writable), $x200 on the code and tables. INIT seeds the LFSR
	from the song number and region; each PLAY (the player's timer IRQ) runs 4-19 random operations: writes
	to a 64-entry table of APU, PPU, player, bank and expansion audio registers (all chips; the ones the
	header enables appear more often), reads of a 32-entry table of registers and memory mixed into the
	LFSR, and RAM writes (internal RAM, $6000-$7FFF, MMC5 ExRAM, FDS PRG scratch).
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch

const BlockSize = 0x1000
const CodeOffset = 0x200
const Origin = 0xF000 + CodeOffset

-- NsfSoundChips
const Vrc6Chip = 0x01
const Vrc7Chip = 0x02
const FdsChip = 0x04
const Mmc5Chip = 0x08
const NamcoChip = 0x10
const SunsoftChip = 0x20

export type Spec = {
	Seed: number,
	SoundChips: number,
	-- Bank setup in the header (16 pages); otherwise 8 pages mapped from the load address
	Banked: boolean,
	Nsfe: boolean,
	-- Header flags (1: PAL)
	Flags: number,
	-- PLAY crashes the CPU (an illegal halt opcode) one time in 32: the player resets the console
	Crash: boolean,
}

-- Register writes: address, AND mask and OR mask of the random value, mask of the random Y offset
type Write = { number }

const function ChipWrites(Chip: number): { Write }
	if Chip == Vrc6Chip then
		return { { 0x9000, 0xFF, 0x00, 0x03 }, { 0xA000, 0xFF, 0x00, 0x03 }, { 0xB000, 0xFF, 0x00, 0x03 } }
	elseif Chip == Vrc7Chip then
		return { { 0x9010, 0x3F, 0x00, 0x00 }, { 0x9030, 0xFF, 0x00, 0x00 } }
	elseif Chip == FdsChip then
		return { { 0x4040, 0xFF, 0x00, 0x3F }, { 0x4080, 0xFF, 0x00, 0x0F }, { 0x4089, 0x83, 0x00, 0x00 } }
	elseif Chip == Mmc5Chip then
		return { { 0x5000, 0xFF, 0x00, 0x0F }, { 0x5010, 0xFF, 0x00, 0x01 }, { 0x5015, 0xFF, 0x00, 0x00 } }
	elseif Chip == NamcoChip then
		return { { 0xF800, 0xFF, 0x00, 0x00 }, { 0x4800, 0xFF, 0x00, 0x00 } }
	end

	return { { 0xC000, 0x0F, 0x00, 0x00 }, { 0xE000, 0xFF, 0x00, 0x00 } }
end

const Chips = { Vrc6Chip, Vrc7Chip, FdsChip, Mmc5Chip, NamcoChip, SunsoftChip }

const BaseWrites = {
	{ 0x4000, 0xFF, 0x00, 0x0F }, { 0x4010, 0xFF, 0x00, 0x03 }, { 0x4015, 0xFF, 0x00, 0x00 },
	{ 0x4017, 0xFF, 0x00, 0x00 }, { 0x4014, 0x07, 0x00, 0x00 }, { 0x4100, 0xFF, 0x00, 0x00 },
	{ 0x2000, 0xFF, 0x00, 0x07 }, { 0x5205, 0xFF, 0x00, 0x01 }, { 0x5FF8, 0x1F, 0x00, 0x07 },
	{ 0x5FF6, 0x1F, 0x00, 0x01 }, { 0x4000, 0xFF, 0x00, 0x0F }, { 0x4000, 0xFF, 0x00, 0x0F },
}

-- Reads: address and the mask of the random Y offset
const Reads = {
	{ 0x2002, 0x00 }, { 0x2000, 0x07 }, { 0x4015, 0x00 }, { 0x4016, 0x01 },
	{ 0x4100, 0xFF }, { 0x4800, 0x00 }, { 0x4040, 0x3F }, { 0x4090, 0x07 },
	{ 0x5205, 0x01 }, { 0x5C00, 0xFF }, { 0x5F00, 0xFF }, { 0x6000, 0xFF },
	{ 0x7000, 0xFF }, { 0x8000, 0xFF }, { 0x9000, 0xFF }, { 0xA000, 0xFF },
	{ 0xB000, 0xFF }, { 0xC000, 0xFF }, { 0xD000, 0xFF }, { 0xE000, 0xFF },
	{ 0xF000, 0xFF }, { 0xFFFC, 0x03 }, { 0x4018, 0x07 }, { 0x4020, 0xFF },
	{ 0x6100, 0xFF }, { 0x8100, 0xFF }, { 0xC100, 0xFF }, { 0x4800, 0x00 },
	{ 0x4092, 0x01 }, { 0x5206, 0x00 }, { 0x2004, 0x00 }, { 0x4015, 0x00 },
}

-- RAM write pages (high bytes; the low byte is random)
const RamPages = {
	0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x60, 0x61, 0x70, 0x71, 0x5C, 0x5D, 0x5E, 0x81, 0x91, 0xD1,
}

const function EmitTable(Asm: Assembler.Assembler, Name: string, Values: { number })
	Label(Asm, Name)

	for _, Value in Values do
		Emit(Asm, Value)
	end
end

const function Column(Rows: { { number } }, Index: number, Transform: (number) -> number): { number }
	const Values: { number } = {}

	for _, Row in Rows do
		table.insert(Values, Transform(Row[Index]))
	end

	return Values
end

const function Low(Value: number): number
	return Value % 0x100
end

const function High(Value: number): number
	return Value // 0x100
end

const function Same(Value: number): number
	return Value
end

-- The 64 write table entries: the base registers, every chip's, then the enabled chips' repeated
const function BuildWrites(SoundChips: number): { Write }
	const Writes = table.clone(BaseWrites)

	for _, Chip in Chips do
		for _, Entry in ChipWrites(Chip) do
			table.insert(Writes, Entry)
		end
	end

	const Enabled: { Write } = {}

	for _, Chip in Chips do
		if bit32.btest(SoundChips, Chip) then
			for _, Entry in ChipWrites(Chip) do
				table.insert(Enabled, Entry)
			end
		end
	end

	local Index = 0

	while #Writes < 64 do
		if #Enabled > 0 and Index % 3 ~= 2 then
			table.insert(Writes, Enabled[Index % #Enabled + 1])
		else
			table.insert(Writes, BaseWrites[Index % #BaseWrites + 1])
		end

		Index += 1
	end

	return Writes
end

-- The block's code and the address of PLAY
const function AssembleBlock(Spec: Spec): (buffer, number)
	const Asm = Assembler.New(Origin)
	const Writes = BuildWrites(Spec.SoundChips)

	-- INIT: A = song, X = region; seeds the LFSR from them. The BIOS runs it with IRQs enabled, but PLAY
	-- must not interrupt it (both use the same zero page)
	Label(Asm, "Init")
	Emit(Asm, 0x78, 0x85, 0x02, 0x86, 0x03) -- SEI, STA $02, STX $03
	Assembler.EmitSeed(Asm, Spec.Seed)
	Emit(Asm, 0xA5, 0x00, 0x45, 0x02, 0x09, 0x01, 0x85, 0x00) -- LDA $00, EOR $02, ORA #1, STA $00
	Emit(Asm, 0xA5, 0x01, 0x45, 0x03, 0x85, 0x01) -- LDA $01, EOR $03, STA $01
	EmitAbsolute(Asm, 0x20, "Play") -- one PLAY's worth of operations
	Emit(Asm, 0x60) -- RTS

	-- The player's PLAY (INIT calls Play itself and never crashes)
	Label(Asm, "PlayEntry")
	if Spec.Crash then
		EmitAbsolute(Asm, 0x20, "Random")
		Emit(Asm, 0xC9, 0x08) -- CMP #8
		EmitBranch(Asm, 0xB0, "Play") -- BCS
		Emit(Asm, 0x02) -- HLT
	end

	-- PLAY: 4-19 random operations
	Label(Asm, "Play")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x18, 0x69, 0x04, 0x85, 0x04) -- AND #$0F, CLC, ADC #4, STA $04
	Label(Asm, "PlayLoop")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xC9, 0x05) -- AND #7, CMP #5
	EmitBranch(Asm, 0xB0, "PlayNotWrite") -- BCS
	EmitAbsolute(Asm, 0x20, "OpWrite")
	EmitAbsolute(Asm, 0x4C, "PlayNext")
	Label(Asm, "PlayNotWrite")
	Emit(Asm, 0xC9, 0x07) -- CMP #7
	EmitBranch(Asm, 0xB0, "PlayRam") -- BCS
	EmitAbsolute(Asm, 0x20, "OpRead")
	EmitAbsolute(Asm, 0x4C, "PlayNext")
	Label(Asm, "PlayRam")
	EmitAbsolute(Asm, 0x20, "OpRam")
	Label(Asm, "PlayNext")
	Emit(Asm, 0xC6, 0x04) -- DEC $04
	EmitBranch(Asm, 0xD0, "PlayLoop")
	Emit(Asm, 0x60) -- RTS

	-- Register write: value = (random AND mask) OR bits, to address + (random AND Y mask)
	Label(Asm, "OpWrite")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0xA8) -- AND #$3F, TAY
	EmitAbsolute(Asm, 0xB9, "WriteLow")
	Emit(Asm, 0x85, 0x12) -- STA $12
	EmitAbsolute(Asm, 0xB9, "WriteHigh")
	Emit(Asm, 0x85, 0x13) -- STA $13
	EmitAbsolute(Asm, 0xB9, "WriteOffset")
	Emit(Asm, 0x85, 0x14) -- STA $14
	EmitAbsolute(Asm, 0xB9, "WriteOr")
	Emit(Asm, 0x85, 0x15) -- STA $15
	EmitAbsolute(Asm, 0xB9, "WriteAnd")
	Emit(Asm, 0x85, 0x16) -- STA $16
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x14, 0xA8) -- AND $14, TAY
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x16, 0x05, 0x15) -- AND $16, ORA $15
	Emit(Asm, 0x91, 0x12, 0x60) -- STA ($12),Y, RTS

	-- Read mixed into the LFSR
	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0xA8) -- AND #$1F, TAY
	EmitAbsolute(Asm, 0xB9, "ReadLow")
	Emit(Asm, 0x85, 0x12) -- STA $12
	EmitAbsolute(Asm, 0xB9, "ReadHigh")
	Emit(Asm, 0x85, 0x13) -- STA $13
	EmitAbsolute(Asm, 0xB9, "ReadOffset")
	Emit(Asm, 0x85, 0x14) -- STA $14
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x14, 0xA8) -- AND $14, TAY
	Emit(Asm, 0xB1, 0x12) -- LDA ($12),Y
	Emit(Asm, 0x45, 0x01, 0x85, 0x01, 0x60) -- EOR $01, STA $01, RTS

	-- RAM write to a random page of the table
	Label(Asm, "OpRam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8) -- AND #$0F, TAY
	EmitAbsolute(Asm, 0xB9, "RamPages")
	Emit(Asm, 0x85, 0x13) -- STA $13
	Emit(Asm, 0xA9, 0x00, 0x85, 0x12) -- LDA #0, STA $12
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA8) -- TAY
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x91, 0x12, 0x60) -- STA ($12),Y, RTS

	Assembler.EmitRandom(Asm)

	EmitTable(Asm, "WriteLow", Column(Writes, 1, Low))
	EmitTable(Asm, "WriteHigh", Column(Writes, 1, High))
	EmitTable(Asm, "WriteAnd", Column(Writes, 2, Same))
	EmitTable(Asm, "WriteOr", Column(Writes, 3, Same))
	EmitTable(Asm, "WriteOffset", Column(Writes, 4, Same))
	EmitTable(Asm, "ReadLow", Column(Reads, 1, Low))
	EmitTable(Asm, "ReadHigh", Column(Reads, 1, High))
	EmitTable(Asm, "ReadOffset", Column(Reads, 2, Same))
	EmitTable(Asm, "RamPages", RamPages)

	const Code = Assembler.Finish(Asm)

	assert(CodeOffset + buffer.len(Code) <= BlockSize, "NSF fuzz block too large")

	return Code, Asm.Labels.PlayEntry
end

-- The PRG image from $8000 (PageCount blocks, each the page id and filler, scratch and the code) and the
-- address of PLAY
const function BuildImage(Spec: Spec, PageCount: number): (buffer, number)
	const Code, PlayAddress = AssembleBlock(Spec)
	const Image = buffer.create(PageCount * BlockSize)

	for Page = 0, PageCount - 1 do
		const Base = Page * BlockSize

		buffer.writeu8(Image, Base, Page)

		for Offset = 1, CodeOffset - 1 do
			buffer.writeu8(Image, Base + Offset, Assembler.Filler(Base + Offset, Spec.Seed))
		end

		buffer.copy(Image, Base + CodeOffset, Code)
	end

	return Image, PlayAddress
end

const function Random(State: { number }): number
	State[1] = (State[1] * 1103515245 + 12345) % 0x80000000

	return State[1] // 0x10000
end

const function Make(Spec: Spec): buffer
	const State = { Spec.Seed }
	const PageCount = if Spec.Banked then 16 else 8
	const Image, PlayAddress = BuildImage(Spec, PageCount)

	-- The data starts mid-page (its load address), before the code of page 0
	const Lead = Random(State) % CodeOffset
	const LoadAddress = 0x8000 + Lead
	const Data = buffer.create(buffer.len(Image) - Lead)

	buffer.copy(Data, 0, Image, Lead)

	const BankSetup = table.create(8, 0)

	if Spec.Banked then
		for Index = 1, 8 do
			BankSetup[Index] = Random(State) % 0x20
		end

		BankSetup[8] += 1
	end

	const TotalSongs = Random(State) % 8 + 1
	-- Includes 0 and past the last song (both start song 1)
	const StartingSong = Random(State) % (TotalSongs + 2)
	const PlaySpeed = 2000 + Random(State) % 18000
	const InitAddress = 0xF000 + CodeOffset

	if Spec.Nsfe then
		const Chunks: { { Id: string, Data: buffer } } = {}
		const Info = buffer.create(10)

		buffer.writeu16(Info, 0, LoadAddress)
		buffer.writeu16(Info, 2, InitAddress)
		buffer.writeu16(Info, 4, PlayAddress)
		buffer.writeu8(Info, 6, Spec.Flags)
		buffer.writeu8(Info, 7, Spec.SoundChips)
		buffer.writeu8(Info, 8, TotalSongs)
		-- NSFe songs are 0-based
		buffer.writeu8(Info, 9, (StartingSong + 0xFF) % 0x100)
		table.insert(Chunks, { Id = "INFO", Data = Info })
		table.insert(Chunks, { Id = "auth", Data = buffer.fromstring("Fuzz\0Fuzz\0\0Seed\0") })

		if Spec.Banked then
			const Bank = buffer.create(8)

			for Index = 1, 8 do
				buffer.writeu8(Bank, Index - 1, BankSetup[Index])
			end

			table.insert(Chunks, { Id = "BANK", Data = Bank })
		end

		table.insert(Chunks, { Id = "zzzz", Data = buffer.fromstring("skipped") })
		table.insert(Chunks, { Id = "DATA", Data = Data })
		table.insert(Chunks, { Id = "NEND", Data = buffer.create(0) })

		local Size = 4

		for _, Chunk in Chunks do
			Size += 8 + buffer.len(Chunk.Data)
		end

		const File = buffer.create(Size)

		buffer.writestring(File, 0, "NSFE")

		local Position = 4

		for _, Chunk in Chunks do
			buffer.writeu32(File, Position, buffer.len(Chunk.Data))
			buffer.writestring(File, Position + 4, Chunk.Id)
			buffer.copy(File, Position + 8, Chunk.Data)
			Position += 8 + buffer.len(Chunk.Data)
		end

		return File
	end

	const File = buffer.create(0x80 + buffer.len(Data))

	buffer.writestring(File, 0, "NESM\x1A")
	buffer.writeu8(File, 0x05, 1)
	buffer.writeu8(File, 0x06, TotalSongs)
	buffer.writeu8(File, 0x07, StartingSong)
	buffer.writeu16(File, 0x08, LoadAddress)
	buffer.writeu16(File, 0x0A, InitAddress)
	buffer.writeu16(File, 0x0C, PlayAddress)
	buffer.writestring(File, 0x0E, "Fuzz")
	buffer.writeu16(File, 0x6E, PlaySpeed)

	for Index = 1, 8 do
		buffer.writeu8(File, 0x70 + Index - 1, BankSetup[Index])
	end

	buffer.writeu16(File, 0x78, PlaySpeed + 3000)
	buffer.writeu8(File, 0x7A, Spec.Flags)
	buffer.writeu8(File, 0x7B, Spec.SoundChips)
	buffer.copy(File, 0x80, Data)

	return File
end

return Make
