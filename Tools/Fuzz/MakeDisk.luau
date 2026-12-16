--!optimize 2

--[[
	Builds a synthetic one-sided Famicom Disk System image that exercises the FDS hardware for differential
	checks against MesenCE (run with the real BIOS).

	The disk holds a program loaded to $D000, the NMI/reset/IRQ vectors at $DFF6, 8 KB of CHR and a final
	one-byte file written to $2000 that enables NMI, whose third vector starts the program (the usual
	homebrew boot, no license file). The program routes the BIOS's NMI and IRQ dispatch to its own handlers
	and loops over random operations driven by a 16-bit LFSR: audio register and wavetable writes
	($4040-$408F), disk/timer control writes ($4020-$4027, $4023 keeping the disk registers and the
	watchdog on), delay loops running only from PRG RAM (so the watchdog fires), status reads ($4030-$4033, $4090-$4097) mixed back into the LFSR and RAM writes. IRQs
	acknowledge the timer and make another audio write.
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch

const Origin = 0xD000
const SideCapacity = 65500

const function AssembleProgram(Seed: number): (buffer, number, number, number)
	const Asm = Assembler.New(Origin)

	Label(Asm, "Reset")
	Emit(Asm, 0x78, 0xD8, 0xA2, 0xFF, 0x9A) -- SEI, CLD, LDX #$FF, TXS
	Emit(Asm, 0xA9, 0x40, 0x8D, 0x17, 0x40) -- LDA #$40, STA $4017 (no APU frame IRQ)
	Assembler.EmitSeed(Asm, Seed)
	Emit(Asm, 0xA9, 0x00, 0x8D, 0x00, 0x20) -- LDA #0, STA $2000 (NMI off)
	Emit(Asm, 0xA9, 0xC0, 0x8D, 0x00, 0x01, 0x8D, 0x01, 0x01) -- LDA #$C0, STA $0100, STA $0101 (game vectors)
	EmitAbsolute(Asm, 0x20, "WriteVectors")
	Label(Asm, "Wait1")
	Emit(Asm, 0x2C, 0x02, 0x20) -- BIT $2002
	EmitBranch(Asm, 0x10, "Wait1")
	Label(Asm, "Wait2")
	Emit(Asm, 0x2C, 0x02, 0x20)
	EmitBranch(Asm, 0x10, "Wait2")
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20) -- LDA #$80, STA $2000 (NMI on)
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- LDA #$1E, STA $2001 (rendering on)
	Emit(Asm, 0x58) -- CLI

	Label(Asm, "Main")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07) -- AND #$07
	Emit(Asm, 0xC9, 0x04) -- CMP #$04
	EmitBranch(Asm, 0x90, "OpAudio") -- BCC (0-3)
	EmitBranch(Asm, 0xF0, "OpControl") -- BEQ (4)
	Emit(Asm, 0xC9, 0x06)
	EmitBranch(Asm, 0x90, "OpRead") -- BCC (5)
	Emit(Asm, 0xC9, 0x07)
	EmitBranch(Asm, 0xD0, "OpRam") -- BNE (6)

	-- Delay loop touching only PRG RAM (7), so the DRAM refresh watchdog can underflow
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xAA, 0xE8) -- AND #$07, TAX, INX
	Label(Asm, "DelayOuter")
	Emit(Asm, 0xA0, 0x00) -- LDY #0
	Label(Asm, "DelayInner")
	Emit(Asm, 0x88) -- DEY
	EmitBranch(Asm, 0xD0, "DelayInner")
	Emit(Asm, 0xCA) -- DEX
	EmitBranch(Asm, 0xD0, "DelayOuter")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- RAM write ($8000-$BFFF)
	Label(Asm, "OpRam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x10) -- STA $10
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0x09, 0x80, 0x85, 0x11) -- AND #$3F, ORA #$80, STA $11
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10) -- LDY #0, STA ($10),Y
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "OpAudio")
	EmitAbsolute(Asm, 0x20, "WriteAudio")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- $4020-$4027; $4023 keeps the disk registers and the watchdog IRQ enabled
	Label(Asm, "OpControl")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0x09, 0x20, 0x85, 0x10) -- AND #$07, ORA #$20, STA $10
	Emit(Asm, 0xA9, 0x40, 0x85, 0x11) -- LDA #$40, STA $11
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA4, 0x10, 0xC0, 0x23) -- LDY $10, CPY #$23
	EmitBranch(Asm, 0xD0, "ControlWrite") -- BNE
	Emit(Asm, 0x09, 0x81) -- ORA #$81
	Label(Asm, "ControlWrite")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10) -- LDY #0, STA ($10),Y
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Status reads ($4030-$4033 or $4090-$4097) mixed into the LFSR
	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8, 0x29, 0x08) -- AND #$0F, TAY, AND #$08
	EmitBranch(Asm, 0xF0, "ReadAudio") -- BEQ
	Emit(Asm, 0x98, 0x29, 0x03, 0x09, 0x30) -- TYA, AND #$03, ORA #$30
	EmitBranch(Asm, 0xD0, "ReadGo") -- BNE (always)
	Label(Asm, "ReadAudio")
	Emit(Asm, 0x98, 0x09, 0x90) -- TYA, ORA #$90
	Label(Asm, "ReadGo")
	Emit(Asm, 0x85, 0x10, 0xA9, 0x40, 0x85, 0x11) -- STA $10, LDA #$40, STA $11
	Emit(Asm, 0xA0, 0x00, 0xB1, 0x10) -- LDY #0, LDA ($10),Y
	Emit(Asm, 0x45, 0x00, 0x09, 0x01, 0x85, 0x00) -- EOR $00, ORA #1, STA $00
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Random value to the wavetable ($4040-$407F) or the audio registers ($4080-$408F)
	Label(Asm, "WriteAudio")
	EmitAbsolute(Asm, 0x20, "Random")
	EmitBranch(Asm, 0x30, "AudioWave") -- BMI
	Emit(Asm, 0x29, 0x0F, 0x09, 0x80) -- AND #$0F, ORA #$80
	EmitBranch(Asm, 0xD0, "AudioGo") -- BNE (always)
	Label(Asm, "AudioWave")
	Emit(Asm, 0x29, 0x3F, 0x09, 0x40) -- AND #$3F, ORA #$40
	Label(Asm, "AudioGo")
	Emit(Asm, 0x85, 0x10, 0xA9, 0x40, 0x85, 0x11) -- STA $10, LDA #$40, STA $11
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10, 0x60) -- LDY #0, STA ($10),Y, RTS

	-- NMI vector 3 -> Nmi, IRQ vector -> Irq (the vectors file starts the program through NMI vector 3)
	Label(Asm, "WriteVectors")
	Assembler.EmitImmediate(Asm, 0xA9, "Nmi", false)
	Emit(Asm, 0x8D, 0xFA, 0xDF) -- LDA #<Nmi, STA $DFFA
	Assembler.EmitImmediate(Asm, 0xA9, "Nmi", true)
	Emit(Asm, 0x8D, 0xFB, 0xDF) -- LDA #>Nmi, STA $DFFB
	Assembler.EmitImmediate(Asm, 0xA9, "Irq", false)
	Emit(Asm, 0x8D, 0xFE, 0xDF) -- LDA #<Irq, STA $DFFE
	Assembler.EmitImmediate(Asm, 0xA9, "Irq", true)
	Emit(Asm, 0x8D, 0xFF, 0xDF, 0x60) -- LDA #>Irq, STA $DFFF, RTS

	Assembler.EmitRandom(Asm)

	Label(Asm, "Nmi")
	Emit(Asm, 0x48, 0xAD, 0x02, 0x20) -- PHA, LDA $2002
	Emit(Asm, 0xA9, 0x02, 0x8D, 0x14, 0x40) -- LDA #$02, STA $4014 (OAM DMA from $0200)
	Emit(Asm, 0x68, 0x40) -- PLA, RTI

	Label(Asm, "Irq")
	Emit(Asm, 0x48, 0x98, 0x48, 0x8A, 0x48) -- PHA, TYA, PHA, TXA, PHA
	Emit(Asm, 0xAD, 0x30, 0x40) -- LDA $4030 (acknowledge the timer and watchdog)
	EmitAbsolute(Asm, 0x20, "WriteAudio")
	Emit(Asm, 0x68, 0xAA, 0x68, 0xA8, 0x68, 0x40) -- PLA, TAX, PLA, TAY, PLA, RTI

	const Program = Assembler.Finish(Asm)
	return Program, Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

const function WriteString(Bytes: { number }, Text: string)
	for Index = 1, #Text do
		table.insert(Bytes, string.byte(Text, Index))
	end
end

-- A file header block and its data block
const function AddFile(Bytes: { number }, Number: number, Name: string, Address: number, Kind: number, Data: buffer)
	const Size = buffer.len(Data)
	table.insert(Bytes, 3)
	table.insert(Bytes, Number)
	table.insert(Bytes, Number)
	WriteString(Bytes, Name)
	table.insert(Bytes, Address % 0x100)
	table.insert(Bytes, Address // 0x100)
	table.insert(Bytes, Size % 0x100)
	table.insert(Bytes, Size // 0x100)
	table.insert(Bytes, Kind)
	table.insert(Bytes, 4)
	for Index = 0, Size - 1 do
		table.insert(Bytes, buffer.readu8(Data, Index))
	end
end

const function MakeDisk(Seed: number): buffer
	const Program, NmiAddress, ResetAddress, IrqAddress = AssembleProgram(Seed)

	const Vectors = buffer.create(10)
	buffer.writeu16(Vectors, 0, NmiAddress)
	buffer.writeu16(Vectors, 2, NmiAddress)
	buffer.writeu16(Vectors, 4, ResetAddress)
	buffer.writeu16(Vectors, 6, ResetAddress)
	buffer.writeu16(Vectors, 8, IrqAddress)

	const Chr = buffer.create(0x2000)
	for Position = 0, 0x1FFF do
		buffer.writeu8(Chr, Position, Assembler.Filler(Position + 0x1000000, Seed))
	end

	const Start = buffer.create(1)
	buffer.writeu8(Start, 0, 0x80)

	const Bytes: { number } = {}
	-- Disk info block: "*NINTENDO-HVC*", maker, name, version, side, disk, type, boot file id, dates
	table.insert(Bytes, 1)
	WriteString(Bytes, "*NINTENDO-HVC*")
	table.insert(Bytes, 0)
	WriteString(Bytes, "FUZ ")
	for _, Byte in { 0, 0, 0, 0, 0, 0x06, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x92, 0x04, 0x17, 0x49, 0x61, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x92, 0x04, 0x17, 0x00, 0x80, 0x00, 0x00, 0x07, 0x00, 0x00, 0x00, 0x00 } do
		table.insert(Bytes, Byte)
	end
	assert(#Bytes == 56, "disk info block size")

	-- File amount block
	table.insert(Bytes, 2)
	table.insert(Bytes, 4)

	AddFile(Bytes, 0, "FUZZPRG ", Origin, 0, Program)
	AddFile(Bytes, 1, "FUZZVEC ", 0xDFF6, 0, Vectors)
	AddFile(Bytes, 2, "FUZZGO  ", 0x2000, 0, Start)
	AddFile(Bytes, 3, "FUZZCHR ", 0x0000, 1, Chr)

	const Image = buffer.create(16 + SideCapacity)
	buffer.writestring(Image, 0, "FDS\x1A")
	buffer.writeu8(Image, 4, 1)
	for Index, Byte in Bytes do
		buffer.writeu8(Image, 16 + Index - 1, Byte)
	end
	return Image
end

return MakeDisk
