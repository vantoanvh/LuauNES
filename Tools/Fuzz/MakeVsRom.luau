--!optimize 2

--[[
	Builds synthetic VS. System (mapper 99) ROMs for differential checks against MesenCE, single and
	DualSystem; there are no VS test ROMs.

	Every 8 KB PRG bank holds the same program (assembled for $E000, with the vectors at the end), so both
	consoles of a DualSystem image run it from their own banks; the first bytes of each bank are its id and
	filler, CHR is unique per byte. Each console seeds its LFSR from the main/sub bit of $4016, turns on
	rendering and NMI and loops over random operations: $4016 writes (strobe, the main/sub bit that hands the
	shared work RAM to one console and raises the other's IRQ, the PRG/CHR select bit), $4016/$4017 reads
	(DIP switches, main/sub, controllers), work RAM reads and writes, $4020-$5FFF reads and writes (the
	protection ports at $5E00/$5E01), PRG reads through the switchable $8000 bank, PPU and APU writes, spins
	reading the shared RAM every 4 cycles and CLI windows of random length. The IRQ handler mixes in where
	it interrupted the window and returns with IRQs disabled, so the other console's level IRQ cannot starve
	the main loop; together with the spins this makes the consoles' interleaving observable to the cycle.
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch
const Filler = Assembler.Filler

const BlockSize = 0x2000
const Origin = 0xE000 + 0x100

export type Spec = {
	Seed: number,
	PrgSize: number,
	ChrSize: number,
	-- NES 2.0 header with the VS type and PPU model; else iNES with the VS flag
	Nes20: boolean,
	VsType: number,
	PpuModel: number,
	-- NES 2.0 only: the input type (byte 15) and the work RAM size as 64 << WorkRamShift (byte 10)
	InputType: number,
	WorkRamShift: number,
	HasBattery: boolean,
}

-- Reads mixed into the LFSR: address and the mask of the random Y offset
const Reads = {
	{ 0x4016, 0x01 }, { 0x4016, 0x01 }, { 0x4017, 0x00 }, { 0x6000, 0xFF },
	{ 0x6700, 0xFF }, { 0x7F00, 0xFF }, { 0x5E00, 0x01 }, { 0x5E01, 0x00 },
	{ 0x5E01, 0x00 }, { 0x4020, 0xFF }, { 0x5000, 0xFF }, { 0x8000, 0xFF },
	{ 0x9F00, 0xFF }, { 0x2002, 0x00 }, { 0x2000, 0x07 }, { 0x4015, 0x00 },
}

-- Writes: address, AND mask, OR mask of the random value, mask of the random Y offset
const Writes = {
	{ 0x4016, 0x07, 0x00, 0x00 }, { 0x4016, 0x07, 0x00, 0x00 }, { 0x4016, 0x07, 0x00, 0x00 }, { 0x4016, 0x07, 0x00, 0x00 },
	{ 0x6000, 0xFF, 0x00, 0xFF }, { 0x6700, 0xFF, 0x00, 0xFF }, { 0x7800, 0xFF, 0x00, 0xFF }, { 0x6000, 0xFF, 0x00, 0xFF },
	{ 0x4020, 0xFF, 0x00, 0xFF }, { 0x5E00, 0xFF, 0x00, 0x01 }, { 0x2000, 0xFF, 0x80, 0x00 }, { 0x2001, 0xFF, 0x08, 0x00 },
	{ 0x2005, 0xFF, 0x00, 0x00 }, { 0x4000, 0xFF, 0x00, 0x0F }, { 0x4015, 0x0F, 0x00, 0x00 }, { 0x0200, 0xFF, 0x00, 0xFF },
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

-- The program and its NMI, reset and IRQ addresses
const function AssembleProgram(Seed: number): (buffer, number, number, number)
	const Asm = Assembler.New(Origin)

	Label(Asm, "Reset")
	Emit(Asm, 0x78, 0xD8, 0xA2, 0xFF, 0x9A) -- SEI, CLD, LDX #$FF, TXS
	Emit(Asm, 0xA9, 0x40, 0x8D, 0x17, 0x40) -- LDA #$40, STA $4017 (no APU frame IRQ)
	Assembler.EmitSeed(Asm, Seed)
	-- The sub console (bit 7 of $4016) runs from another LFSR state
	Emit(Asm, 0xAD, 0x16, 0x40, 0x29, 0x80, 0x45, 0x01, 0x85, 0x01) -- LDA $4016, AND #$80, EOR $01, STA $01
	Label(Asm, "Wait1")
	Emit(Asm, 0x2C, 0x02, 0x20) -- BIT $2002
	EmitBranch(Asm, 0x10, "Wait1")
	Label(Asm, "Wait2")
	Emit(Asm, 0x2C, 0x02, 0x20)
	EmitBranch(Asm, 0x10, "Wait2")
	-- Palette and nametable bytes from the LFSR
	Emit(Asm, 0xA9, 0x3F, 0x8D, 0x06, 0x20, 0xA9, 0x00, 0x8D, 0x06, 0x20) -- $2006 = $3F00
	Emit(Asm, 0xA0, 0x20) -- LDY #$20
	Label(Asm, "Palette")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x07, 0x20, 0x88) -- STA $2007, DEY
	EmitBranch(Asm, 0xD0, "Palette")
	Emit(Asm, 0xA9, 0x20, 0x8D, 0x06, 0x20, 0xA9, 0x00, 0x8D, 0x06, 0x20) -- $2006 = $2000
	Emit(Asm, 0xA0, 0x00) -- LDY #0
	Label(Asm, "Nametable")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x07, 0x20, 0x8D, 0x07, 0x20, 0x8D, 0x07, 0x20, 0x8D, 0x07, 0x20, 0x88) -- 4x STA $2007, DEY
	EmitBranch(Asm, 0xD0, "Nametable")
	Emit(Asm, 0xA9, 0x00, 0x8D, 0x05, 0x20, 0x8D, 0x05, 0x20) -- scroll 0
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20) -- LDA #$80, STA $2000 (NMI on)
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- LDA #$1E, STA $2001 (rendering on)

	Label(Asm, "Loop")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xC9, 0x03) -- AND #7, CMP #3
	EmitBranch(Asm, 0xB0, "NotWrite") -- BCS
	EmitAbsolute(Asm, 0x20, "OpWrite")
	EmitAbsolute(Asm, 0x4C, "Loop")
	Label(Asm, "NotWrite")
	Emit(Asm, 0xC9, 0x05) -- CMP #5
	EmitBranch(Asm, 0xB0, "NotRead") -- BCS
	EmitAbsolute(Asm, 0x20, "OpRead")
	EmitAbsolute(Asm, 0x4C, "Loop")
	Label(Asm, "NotRead")
	Emit(Asm, 0xC9, 0x06) -- CMP #6
	EmitBranch(Asm, 0xB0, "Window") -- BCS
	-- Shared RAM read every 4 cycles, summed with carries: shows the cycle its access moved
	Emit(Asm, 0x18, 0xA5, 0x01) -- CLC, LDA $01
	for _ = 1, 16 do
		Emit(Asm, 0x6D, 0x00, 0x60) -- ADC $6000
	end
	Emit(Asm, 0x85, 0x01) -- STA $01
	EmitAbsolute(Asm, 0x4C, "Loop")
	-- A window of random length for the IRQ from the other console (taken on the instruction it lands on)
	Label(Asm, "Window")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0xAA, 0xE8, 0x58) -- AND #$3F, TAX, INX, CLI
	Label(Asm, "Delay")
	Emit(Asm, 0xCA) -- DEX
	EmitBranch(Asm, 0xD0, "Delay")
	Emit(Asm, 0x78) -- SEI
	EmitAbsolute(Asm, 0x4C, "Loop")

	-- Write: value = (random AND mask) OR bits, to address + (random AND Y mask)
	Label(Asm, "OpWrite")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8) -- AND #$0F, TAY
	EmitAbsolute(Asm, 0xB9, "WriteLow")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0xB9, "WriteHigh")
	Emit(Asm, 0x85, 0x13)
	EmitAbsolute(Asm, 0xB9, "WriteOffset")
	Emit(Asm, 0x85, 0x14)
	EmitAbsolute(Asm, 0xB9, "WriteOr")
	Emit(Asm, 0x85, 0x15)
	EmitAbsolute(Asm, 0xB9, "WriteAnd")
	Emit(Asm, 0x85, 0x16)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x14, 0xA8) -- AND $14, TAY
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x16, 0x05, 0x15) -- AND $16, ORA $15
	Emit(Asm, 0x91, 0x12, 0x60) -- STA ($12),Y, RTS

	-- Read mixed into the LFSR
	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8) -- AND #$0F, TAY
	EmitAbsolute(Asm, 0xB9, "ReadLow")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0xB9, "ReadHigh")
	Emit(Asm, 0x85, 0x13)
	EmitAbsolute(Asm, 0xB9, "ReadOffset")
	Emit(Asm, 0x85, 0x14)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x25, 0x14, 0xA8) -- AND $14, TAY
	Emit(Asm, 0xB1, 0x12) -- LDA ($12),Y
	Emit(Asm, 0x45, 0x01, 0x85, 0x01, 0x60) -- EOR $01, STA $01, RTS

	-- NMI: OAM DMA from $0200
	Label(Asm, "Nmi")
	Emit(Asm, 0x48, 0xA9, 0x02, 0x8D, 0x14, 0x40, 0x68, 0x40) -- PHA, LDA #2, STA $4014, PLA, RTI

	-- IRQ (the other console's main/sub bit is low): mix in the interrupted X (the window's delay count) and
	-- a $4016 read, return with IRQs disabled
	Label(Asm, "Irq")
	Emit(Asm, 0x48, 0x8A, 0x48, 0x45, 0x00, 0x85, 0x00) -- PHA, TXA, PHA, EOR $00, STA $00
	Emit(Asm, 0xAD, 0x16, 0x40, 0x45, 0x00, 0x09, 0x01, 0x85, 0x00) -- LDA $4016, EOR $00, ORA #1, STA $00
	Emit(Asm, 0xBA, 0xBD, 0x03, 0x01, 0x09, 0x04, 0x9D, 0x03, 0x01) -- TSX, LDA $0103,X, ORA #4, STA $0103,X
	Emit(Asm, 0x68, 0xAA, 0x68, 0x40) -- PLA, TAX, PLA, RTI

	Assembler.EmitRandom(Asm)

	EmitTable(Asm, "WriteLow", Column(Writes, 1, Low))
	EmitTable(Asm, "WriteHigh", Column(Writes, 1, High))
	EmitTable(Asm, "WriteAnd", Column(Writes, 2, Same))
	EmitTable(Asm, "WriteOr", Column(Writes, 3, Same))
	EmitTable(Asm, "WriteOffset", Column(Writes, 4, Same))
	EmitTable(Asm, "ReadLow", Column(Reads, 1, Low))
	EmitTable(Asm, "ReadHigh", Column(Reads, 1, High))
	EmitTable(Asm, "ReadOffset", Column(Reads, 2, Same))

	return Assembler.Finish(Asm), Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

const function Make(Spec: Spec): buffer
	const Program, Nmi, Reset, Irq = AssembleProgram(Spec.Seed)
	assert(0x100 + buffer.len(Program) <= BlockSize - 6, "VS program too large")

	const Prg = buffer.create(Spec.PrgSize)
	for Block = 0, Spec.PrgSize // BlockSize - 1 do
		const Base = Block * BlockSize
		buffer.writeu8(Prg, Base, Block)
		for Offset = 1, 0xFF do
			buffer.writeu8(Prg, Base + Offset, Filler(Base + Offset, Spec.Seed))
		end
		buffer.copy(Prg, Base + 0x100, Program)
		buffer.writeu16(Prg, Base + BlockSize - 6, Nmi)
		buffer.writeu16(Prg, Base + BlockSize - 4, Reset)
		buffer.writeu16(Prg, Base + BlockSize - 2, Irq)
	end

	const Chr = buffer.create(Spec.ChrSize)
	for Position = 0, Spec.ChrSize - 1 do
		buffer.writeu8(Chr, Position, Filler(Position + 0x1000000, Spec.Seed))
	end

	const Header = buffer.create(16)
	buffer.writestring(Header, 0, "NES\x1A")
	buffer.writeu8(Header, 4, Spec.PrgSize // 0x4000)
	buffer.writeu8(Header, 5, Spec.ChrSize // 0x2000)
	-- Mapper 99 ($63), vertical mirroring
	buffer.writeu8(Header, 6, 0x31 + (if Spec.HasBattery then 0x02 else 0))
	-- VS. System flag (console type 1)
	buffer.writeu8(Header, 7, 0x61 + (if Spec.Nes20 then 0x08 else 0))
	if Spec.Nes20 then
		buffer.writeu8(Header, 10, if Spec.HasBattery then Spec.WorkRamShift * 0x10 else Spec.WorkRamShift)
		buffer.writeu8(Header, 13, Spec.VsType * 0x10 + Spec.PpuModel)
		buffer.writeu8(Header, 15, Spec.InputType)
	end

	const Rom = buffer.create(16 + Spec.PrgSize + Spec.ChrSize)
	buffer.copy(Rom, 0, Header)
	buffer.copy(Rom, 16, Prg)
	buffer.copy(Rom, 16 + Spec.PrgSize, Chr)
	return Rom
end

return Make
