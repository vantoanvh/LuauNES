--!optimize 2

--[[
	Builds a synthetic StudyBox BIOS and tape for differential checks against MesenCE (the real BIOS is not
	available).

	BIOS: every 16 KB block holds the same program (assembled for $C000, vectors at the block's end) and
	filler unique to its position, so the switchable $8000 bank shows in reads. The program fills CHR RAM,
	the four nametables and the palette, turns on rendering and NMI (OAM DMA from $0200), starts the tape
	(command $86) and loops over random operations: RAM bank ($4200) and PRG bank ($4201) writes, tape
	commands clocked bit by bit through $4202 (next page, seeks forward and back, page restart), $4202 control
	writes with a drive reset pulse, reads of the tape registers, work RAM and PRG mixed into its LFSR, work
	RAM writes and PPU writes. The IRQ handler reads the tape byte ($4200, which acknowledges it) and status
	and mixes in the interrupted PC, so the IRQ's timing shows.

	Tape: pages of random bytes (byte 5 holds the page number seeks look for) with short lead-ins, and the
	tape audio as a mono 16-bit WAV at the given rate (or an unusable 8-bit WAV, or none).
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch
const Filler = Assembler.Filler

const Origin = 0xC000
const BlockSize = 0x4000
const BiosSize = 0x40000

export type Spec = {
	Seed: number,
	PageCount: number,
	-- "wav16" (usable), "wav8" (unusable: 44100 Hz timing, no audio) or "none"
	AudioKind: string,
	SampleRate: number,
}

-- Tape commands sent by the program: mostly next page, some seeks and restarts
const Commands = { 0x86, 0x86, 0x86, 0x86, 0x01, 0x41, 0x00, 0x02 }

-- The operations the loop picks from (reads twice as often)
const Operations = { "OpBankRam", "OpBankPrg", "OpCommand", "OpControl", "OpRead", "OpRead", "OpWrite", "OpPpu" }

-- Reads: address and the mask of the random Y offset
const Reads = {
	{ 0x4200, 0x03 }, { 0x4200, 0x00 }, { 0x4201, 0x00 }, { 0x4300, 0xFF },
	{ 0x4400, 0xFF }, { 0x4F00, 0xFF }, { 0x5000, 0xFF }, { 0x5F00, 0xFF },
	{ 0x6000, 0xFF }, { 0x6F00, 0xFF }, { 0x7000, 0xFF }, { 0x7F00, 0xFF },
	{ 0x8000, 0xFF }, { 0xA000, 0xFF }, { 0xBF00, 0xFF }, { 0x4202, 0x00 },
}

-- RAM writes: address and the mask of the random Y offset
const Writes = {
	{ 0x4400, 0xFF }, { 0x4800, 0xFF }, { 0x4F00, 0xFF }, { 0x5000, 0xFF },
	{ 0x5800, 0xFF }, { 0x6000, 0xFF }, { 0x6800, 0xFF }, { 0x7000, 0xFF },
	{ 0x7F00, 0xFF }, { 0x0200, 0xFF }, { 0x0300, 0xFF }, { 0x4300, 0xFF },
	{ 0x6000, 0x0F }, { 0x7000, 0x0F }, { 0x5000, 0x0F }, { 0x0200, 0x3F },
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

-- Fills Count pages of PPU memory from $2006 = Page:00 with bytes of the position and the seed
const function EmitPpuFill(Asm: Assembler.Assembler, Name: string, Page: number, Count: number)
	Emit(Asm, 0xA9, Page, 0x8D, 0x06, 0x20, 0xA9, 0x00, 0x8D, 0x06, 0x20) -- $2006 = Page:00
	Emit(Asm, 0xA9, Count, 0x85, 0x13, 0xA0, 0x00) -- LDA #Count, STA $13, LDY #0
	Label(Asm, Name)
	Emit(Asm, 0x98, 0x45, 0x13, 0x65, 0x00, 0x8D, 0x07, 0x20, 0x88) -- TYA, EOR $13, ADC $00, STA $2007, DEY
	EmitBranch(Asm, 0xD0, Name)
	Emit(Asm, 0xC6, 0x13) -- DEC $13
	EmitBranch(Asm, 0xD0, Name)
end

const function AssembleProgram(Seed: number): (buffer, number, number, number)
	const Asm = Assembler.New(Origin)

	Label(Asm, "Reset")
	Emit(Asm, 0x78, 0xD8, 0xA2, 0xFF, 0x9A) -- SEI, CLD, LDX #$FF, TXS
	Emit(Asm, 0xA9, 0x40, 0x8D, 0x17, 0x40) -- LDA #$40, STA $4017 (no APU frame IRQ)
	Assembler.EmitSeed(Asm, Seed)
	Label(Asm, "Wait1")
	Emit(Asm, 0x2C, 0x02, 0x20) -- BIT $2002
	EmitBranch(Asm, 0x10, "Wait1")
	Label(Asm, "Wait2")
	Emit(Asm, 0x2C, 0x02, 0x20)
	EmitBranch(Asm, 0x10, "Wait2")
	EmitPpuFill(Asm, "FillChr", 0x00, 0x20)
	EmitPpuFill(Asm, "FillNametables", 0x20, 0x10)
	EmitPpuFill(Asm, "FillPalette", 0x3F, 0x01)
	Emit(Asm, 0xA9, 0x00, 0x8D, 0x05, 0x20, 0x8D, 0x05, 0x20) -- scroll 0
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20) -- LDA #$80, STA $2000 (NMI on)
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- LDA #$1E, STA $2001 (rendering on)
	-- Decoder and IRQ on, with a drive reset pulse, then start the tape
	Emit(Asm, 0xA9, 0x23, 0x8D, 0x02, 0x42, 0xA9, 0x03, 0x8D, 0x02, 0x42, 0x85, 0x11) -- $4202 = $23, $03; STA $11
	Emit(Asm, 0xA9, 0x86) -- LDA #$86
	EmitAbsolute(Asm, 0x20, "SendCommand")
	Emit(Asm, 0x58) -- CLI

	Label(Asm, "Loop")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xAA) -- AND #7, TAX
	EmitAbsolute(Asm, 0xBD, "OperationLow") -- LDA OperationLow,X
	Emit(Asm, 0x85, 0x14)
	EmitAbsolute(Asm, 0xBD, "OperationHigh") -- LDA OperationHigh,X
	Emit(Asm, 0x85, 0x15)
	EmitAbsolute(Asm, 0x20, "Dispatch")
	EmitAbsolute(Asm, 0x4C, "Loop")

	Label(Asm, "Dispatch")
	Emit(Asm, 0x6C, 0x14, 0x00) -- JMP ($0014)

	Label(Asm, "OpBankRam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x00, 0x42, 0x60) -- STA $4200, RTS

	Label(Asm, "OpBankPrg")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x01, 0x42, 0x60) -- STA $4201, RTS

	Label(Asm, "OpCommand")
	-- Rarely (6 in 256), so pages get read between commands
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xC9, 0x06) -- CMP #6
	EmitBranch(Asm, 0x90, "SendRandomCommand") -- BCC
	Emit(Asm, 0x60) -- RTS
	Label(Asm, "SendRandomCommand")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xAA) -- AND #7, TAX
	EmitAbsolute(Asm, 0xBD, "CommandTable") -- LDA CommandTable,X
	EmitAbsolute(Asm, 0x4C, "SendCommand")

	-- Control bits 1-3 from the LFSR, decoder on, with a drive reset pulse
	Label(Asm, "OpControl")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0E, 0x09, 0x21, 0x8D, 0x02, 0x42) -- AND #$0E, ORA #$21, STA $4202
	Emit(Asm, 0x29, 0xDF, 0x8D, 0x02, 0x42, 0x85, 0x11, 0x60) -- AND #$DF, STA $4202, STA $11, RTS

	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8) -- AND #$0F, TAY
	EmitAbsolute(Asm, 0xB9, "ReadLow")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0xB9, "ReadHigh")
	Emit(Asm, 0x85, 0x13)
	EmitAbsolute(Asm, 0xB9, "ReadOffset")
	Emit(Asm, 0x85, 0x16)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x16, 0xA8) -- AND $16, TAY
	Emit(Asm, 0xB1, 0x12) -- LDA ($12),Y
	-- The NMI count keeps the program out of periodic orbits
	Emit(Asm, 0x45, 0x01, 0x45, 0x17, 0x85, 0x01, 0x60) -- EOR $01, EOR $17, STA $01, RTS

	Label(Asm, "OpWrite")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8) -- AND #$0F, TAY
	EmitAbsolute(Asm, 0xB9, "WriteLow")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0xB9, "WriteHigh")
	Emit(Asm, 0x85, 0x13)
	EmitAbsolute(Asm, 0xB9, "WriteOffset")
	Emit(Asm, 0x85, 0x16)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x16, 0xA8) -- AND $16, TAY
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x91, 0x12, 0x60) -- STA ($12),Y, RTS

	Label(Asm, "OpPpu")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0x8D, 0x06, 0x20) -- AND #$3F, STA $2006
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x06, 0x20) -- STA $2006
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x07, 0x20, 0x60) -- STA $2007, RTS

	-- Clocks the command in A into the drive, bit 7 first: bit 4 high, then low with the bit in bit 7
	Label(Asm, "SendCommand")
	Emit(Asm, 0x85, 0x10, 0xA0, 0x08) -- STA $10, LDY #8
	Label(Asm, "SendBit")
	Emit(Asm, 0xA5, 0x11, 0x09, 0x10, 0x8D, 0x02, 0x42) -- LDA $11, ORA #$10, STA $4202
	Emit(Asm, 0x06, 0x10, 0xA9, 0x00, 0x6A, 0x05, 0x11, 0x8D, 0x02, 0x42) -- ASL $10, LDA #0, ROR, ORA $11, STA $4202
	Emit(Asm, 0x88) -- DEY
	EmitBranch(Asm, 0xD0, "SendBit")
	Emit(Asm, 0x60) -- RTS

	Label(Asm, "Nmi")
	Emit(Asm, 0x48, 0xE6, 0x17, 0xA9, 0x02, 0x8D, 0x14, 0x40, 0x68, 0x40) -- PHA, INC $17, LDA #2, STA $4014, PLA, RTI

	-- Tape IRQ: the byte (acknowledges the IRQ), the status and the interrupted PC (its timing)
	Label(Asm, "Irq")
	Emit(Asm, 0x48) -- PHA
	Emit(Asm, 0xAD, 0x00, 0x42, 0x45, 0x00, 0x09, 0x01, 0x85, 0x00) -- LDA $4200, EOR $00, ORA #1, STA $00
	Emit(Asm, 0xAD, 0x01, 0x42, 0x45, 0x01, 0x85, 0x01) -- LDA $4201, EOR $01, STA $01
	Emit(Asm, 0x8A, 0x48, 0xBA, 0xBD, 0x04, 0x01, 0x45, 0x01, 0x85, 0x01) -- TXA, PHA, TSX, LDA $0104,X (PC low), EOR $01, STA $01
	Emit(Asm, 0x68, 0xAA, 0x68, 0x40) -- PLA, TAX, PLA, RTI

	Assembler.EmitRandom(Asm)

	Label(Asm, "OperationLow")
	for _, Name in Operations do
		Assembler.EmitByte(Asm, Name, false)
	end
	Label(Asm, "OperationHigh")
	for _, Name in Operations do
		Assembler.EmitByte(Asm, Name, true)
	end
	EmitTable(Asm, "CommandTable", Commands)
	EmitTable(Asm, "ReadLow", Column(Reads, 1, Low))
	EmitTable(Asm, "ReadHigh", Column(Reads, 1, High))
	EmitTable(Asm, "ReadOffset", Column(Reads, 2, Same))
	EmitTable(Asm, "WriteLow", Column(Writes, 1, Low))
	EmitTable(Asm, "WriteHigh", Column(Writes, 1, High))
	EmitTable(Asm, "WriteOffset", Column(Writes, 2, Same))

	return Assembler.Finish(Asm), Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

const function MakeBios(Seed: number): buffer
	const Program, Nmi, Reset, Irq = AssembleProgram(Seed)
	assert(buffer.len(Program) <= BlockSize - 6, "StudyBox program too large")
	const Bios = buffer.create(BiosSize)
	for Block = 0, BiosSize // BlockSize - 1 do
		const Base = Block * BlockSize
		buffer.copy(Bios, Base, Program)
		for Offset = buffer.len(Program), BlockSize - 7 do
			buffer.writeu8(Bios, Base + Offset, Filler(Base + Offset, Seed))
		end
		buffer.writeu16(Bios, Base + BlockSize - 6, Nmi)
		buffer.writeu16(Bios, Base + BlockSize - 4, Reset)
		buffer.writeu16(Bios, Base + BlockSize - 2, Irq)
	end
	return Bios
end

-- A RIFF WAVE file of SampleCount filler samples
const function MakeWav(Seed: number, SampleRate: number, BitsPerSample: number, SampleCount: number): buffer
	const DataSize = SampleCount * BitsPerSample // 8
	const Wav = buffer.create(44 + DataSize)
	buffer.writestring(Wav, 0, "RIFF")
	buffer.writeu32(Wav, 4, 36 + DataSize)
	buffer.writestring(Wav, 8, "WAVEfmt ")
	buffer.writeu32(Wav, 16, 16)
	buffer.writeu16(Wav, 20, 1)
	buffer.writeu16(Wav, 22, 1)
	buffer.writeu32(Wav, 24, SampleRate)
	buffer.writeu32(Wav, 28, SampleRate * BitsPerSample // 8)
	buffer.writeu16(Wav, 32, BitsPerSample // 8)
	buffer.writeu16(Wav, 34, BitsPerSample)
	buffer.writestring(Wav, 36, "data")
	buffer.writeu32(Wav, 40, DataSize)
	for Offset = 0, DataSize - 1 do
		buffer.writeu8(Wav, 44 + Offset, Filler(Offset + 0x3000000, Seed))
	end
	return Wav
end

const function MakeTape(Spec: Spec): buffer
	const Chunks: { buffer } = {}
	const Header = buffer.create(12)
	buffer.writestring(Header, 0, "STBX")
	buffer.writeu32(Header, 4, 4)
	buffer.writeu32(Header, 8, 0x100)
	table.insert(Chunks, Header)

	local Draw = 0
	const function Random(): number
		Draw += 1
		return Filler(Draw + 0x2000000, Spec.Seed)
	end

	local AudioOffset = 0
	for Page = 0, Spec.PageCount - 1 do
		const LeadInOffset = AudioOffset + 100 + Random() * 8
		AudioOffset = LeadInOffset + 50 + Random() * 2
		const DataSize = 40 + Random() % 160
		const Chunk = buffer.create(16 + DataSize)
		buffer.writestring(Chunk, 0, "PAGE")
		buffer.writeu32(Chunk, 4, DataSize + 8)
		buffer.writeu32(Chunk, 8, LeadInOffset)
		buffer.writeu32(Chunk, 12, AudioOffset)
		for Offset = 0, DataSize - 1 do
			buffer.writeu8(Chunk, 16 + Offset, Random())
		end
		-- Byte 5: the page number seeks look for
		buffer.writeu8(Chunk, 16 + 5, Page)
		table.insert(Chunks, Chunk)
	end

	if Spec.AudioKind ~= "none" then
		const Wav = MakeWav(Spec.Seed, Spec.SampleRate, if Spec.AudioKind == "wav16" then 16 else 8, AudioOffset + 100000)
		const Chunk = buffer.create(12 + buffer.len(Wav))
		buffer.writestring(Chunk, 0, "AUDI")
		buffer.writeu32(Chunk, 4, buffer.len(Wav) + 4)
		buffer.writeu32(Chunk, 8, 0)
		buffer.copy(Chunk, 12, Wav)
		table.insert(Chunks, Chunk)
	end

	local Size = 0
	for _, Chunk in Chunks do
		Size += buffer.len(Chunk)
	end
	const Tape = buffer.create(Size)
	local Position = 0
	for _, Chunk in Chunks do
		buffer.copy(Tape, Position, Chunk)
		Position += buffer.len(Chunk)
	end
	return Tape
end

-- The BIOS and the tape
const function MakeStudyBox(Spec: Spec): (buffer, buffer)
	return MakeBios(Spec.Seed), MakeTape(Spec)
end

return MakeStudyBox
