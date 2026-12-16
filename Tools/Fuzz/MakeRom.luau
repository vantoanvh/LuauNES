--!optimize 2

--[[
	Builds a synthetic NES 2.0 ROM that exercises a mapper for differential checks against MesenCE.

	Every 1 KB of PRG holds the same 6502 program (assembled for $FC00, with the vectors at the end), so it
	keeps running whatever the mapper banks in at $FC00-$FFFF; the rest of each block is data unique to the
	block, and CHR ROM is unique per byte, so mapping differences show in the hashes. The program loops over
	random operations driven by a 16-bit LFSR: mapper register writes ($4100-$FFFF), reads mixed back into
	the LFSR (so read values steer later writes), work RAM writes, $2006/$2007 traffic and $2000/$2001
	writes. NMI runs OAM DMA from $6000 (work RAM, randomly written); IRQ makes a random register write.
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch
const Filler = Assembler.Filler

export type Variant = {
	MapperId: number,
	SubMapperId: number,
	PrgSize: number,
	ChrRomSize: number,
	ChrRamSize: number,
	HasBattery: boolean,
	Vertical: boolean,
	Seed: number,
}

const Origin = 0xFC00
const BlockSize = 0x400

-- Pointer high byte in A -> $41-$FF (avoids the APU/controller page $40)
const function EmitHighAddress(Asm: Assembler.Assembler, Name: string)
	Emit(Asm, 0xC9, 0x41) -- CMP #$41
	EmitBranch(Asm, 0xB0, Name) -- BCS
	Emit(Asm, 0x09, 0x80) -- ORA #$80
	Label(Asm, Name)
	Emit(Asm, 0x85, 0x11) -- STA $11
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
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20) -- LDA #$80, STA $2000 (NMI on)
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- LDA #$1E, STA $2001 (rendering on)
	Emit(Asm, 0x58) -- CLI

	Label(Asm, "Main")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03) -- AND #$03
	EmitBranch(Asm, 0xF0, "OpWrite")
	Emit(Asm, 0xC9, 0x01)
	EmitBranch(Asm, 0xF0, "OpRead")
	Emit(Asm, 0xC9, 0x02)
	EmitBranch(Asm, 0xF0, "OpPpuTrampoline")

	-- Work RAM write ($6000-$7FFF)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x10) -- STA $10
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x09, 0x60, 0x85, 0x11) -- AND #$1F, ORA #$60, STA $11
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10) -- LDY #0, STA ($10),Y
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "OpWrite")
	EmitAbsolute(Asm, 0x20, "WriteRandom")
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "OpPpuTrampoline")
	EmitAbsolute(Asm, 0x4C, "OpPpu")

	-- Read anywhere in $4100-$FFFF, mixed into the LFSR (kept odd so it never sticks at 0)
	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x10)
	EmitAbsolute(Asm, 0x20, "Random")
	EmitHighAddress(Asm, "ReadHigh")
	Emit(Asm, 0xA0, 0x00, 0xB1, 0x10) -- LDY #0, LDA ($10),Y
	Emit(Asm, 0x45, 0x00, 0x09, 0x01, 0x85, 0x00) -- EOR $00, ORA #1, STA $00
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "OpPpu")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03) -- AND #$03
	EmitBranch(Asm, 0xF0, "PpuWrite")
	Emit(Asm, 0xC9, 0x01)
	EmitBranch(Asm, 0xF0, "PpuRead")
	Emit(Asm, 0xC9, 0x02)
	EmitBranch(Asm, 0xF0, "PpuControl")
	-- $2001 with background and sprites kept on
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x18, 0x8D, 0x01, 0x20) -- ORA #$18, STA $2001
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuControl")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x80, 0x8D, 0x00, 0x20) -- ORA #$80 (NMI stays on), STA $2000
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuWrite")
	EmitAbsolute(Asm, 0x20, "SetPpuAddress")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x07, 0x20) -- STA $2007
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuRead")
	EmitAbsolute(Asm, 0x20, "SetPpuAddress")
	Emit(Asm, 0xAD, 0x07, 0x20, 0xAD, 0x07, 0x20) -- LDA $2007 (twice)
	Emit(Asm, 0x45, 0x01, 0x85, 0x01) -- EOR $01, STA $01
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "SetPpuAddress")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0x8D, 0x06, 0x20) -- AND #$3F, STA $2006
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x06, 0x20, 0x60) -- STA $2006, RTS

	-- Random value to a random address in $4100-$FFFF
	Label(Asm, "WriteRandom")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x10)
	EmitAbsolute(Asm, 0x20, "Random")
	EmitHighAddress(Asm, "WriteHigh")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10, 0x60) -- LDY #0, STA ($10),Y, RTS

	Assembler.EmitRandom(Asm)

	Label(Asm, "Nmi")
	Emit(Asm, 0x48, 0xAD, 0x02, 0x20) -- PHA, LDA $2002
	Emit(Asm, 0xA9, 0x60, 0x8D, 0x14, 0x40) -- LDA #$60, STA $4014 (OAM DMA from work RAM)
	Emit(Asm, 0x68, 0x40) -- PLA, RTI

	Label(Asm, "Irq")
	Emit(Asm, 0x48, 0x98, 0x48, 0x8A, 0x48) -- PHA, TYA, PHA, TXA, PHA
	EmitAbsolute(Asm, 0x20, "WriteRandom")
	Emit(Asm, 0x68, 0xAA, 0x68, 0xA8, 0x68, 0x40) -- PLA, TAX, PLA, TAY, PLA, RTI

	const Program = Assembler.Finish(Asm)
	assert(buffer.len(Program) <= 0x200, "program too large")
	return Program, Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

-- The NES 2.0 image: every BlockSize bytes of PRG hold Program (assembled for $10000 - BlockSize) with the
-- vectors at the block end, the rest filler
const function Build(Spec: Variant, Program: buffer, NmiVector: number, ResetVector: number, IrqVector: number, BlockBytes: number): buffer
	const Prg = buffer.create(Spec.PrgSize)
	for Block = 0, Spec.PrgSize // BlockBytes - 1 do
		const Base = Block * BlockBytes
		buffer.copy(Prg, Base, Program)
		for Offset = buffer.len(Program), BlockBytes - 7 do
			buffer.writeu8(Prg, Base + Offset, Filler(Base + Offset, Spec.Seed))
		end
		buffer.writeu16(Prg, Base + BlockBytes - 6, NmiVector)
		buffer.writeu16(Prg, Base + BlockBytes - 4, ResetVector)
		buffer.writeu16(Prg, Base + BlockBytes - 2, IrqVector)
	end

	const Chr = buffer.create(Spec.ChrRomSize)
	for Position = 0, Spec.ChrRomSize - 1 do
		buffer.writeu8(Chr, Position, Filler(Position + 0x1000000, Spec.Seed))
	end

	-- NES 2.0 header
	const Header = buffer.create(16)
	buffer.writestring(Header, 0, "NES\x1A")
	const PrgUnits = Spec.PrgSize // 0x4000
	const ChrUnits = Spec.ChrRomSize // 0x2000
	buffer.writeu8(Header, 4, PrgUnits % 0x100)
	buffer.writeu8(Header, 5, ChrUnits % 0x100)
	buffer.writeu8(Header, 6, (Spec.MapperId % 0x10) * 0x10 + (if Spec.HasBattery then 0x02 else 0) + (if Spec.Vertical then 0x01 else 0))
	buffer.writeu8(Header, 7, (Spec.MapperId // 0x10 % 0x10) * 0x10 + 0x08)
	buffer.writeu8(Header, 8, Spec.SubMapperId * 0x10 + Spec.MapperId // 0x100 % 0x10)
	buffer.writeu8(Header, 9, (ChrUnits // 0x100) * 0x10 + PrgUnits // 0x100)
	-- 8 KB work RAM, or 8 KB battery-backed save RAM
	buffer.writeu8(Header, 10, if Spec.HasBattery then 0x70 else 0x07)
	buffer.writeu8(Header, 11, if Spec.ChrRamSize > 0 then 0x07 else 0)

	const Rom = buffer.create(16 + Spec.PrgSize + Spec.ChrRomSize)
	buffer.copy(Rom, 0, Header)
	buffer.copy(Rom, 16, Prg)
	buffer.copy(Rom, 16 + Spec.PrgSize, Chr)
	return Rom
end

-- The generic mapper-exercising ROM
const function Make(Spec: Variant): buffer
	const Program, NmiVector, ResetVector, IrqVector = AssembleProgram(Spec.Seed)
	return Build(Spec, Program, NmiVector, ResetVector, IrqVector, BlockSize)
end

return {
	Make = Make,
	Build = Build,
}
