--!optimize 2

--[[
	Builds an NROM-256 test ROM (CHR RAM) for differential input device checks against MesenCE: it fills
	CHR RAM, the nametables and the palette from its LFSR, turns on rendering and NMI, then loops over random
	operations: $4016 strobes (sometimes left high), bursts of $4016 or $4017 reads added into the LFSR state
	(open bus bits included), waits of random length (Zapper reads land anywhere in the frame), palette and
	nametable writes of the LFSR state and $2001 writes with random grayscale and emphasis bits (they change
	what the Zapper's light sensor sees).
]]

const Assembler = require("./Assembler")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch

const Origin = 0x8000
const PrgSize = 0x8000

-- The operations the loop picks from (port reads twice as often)
const Operations = { "OpStrobe", "OpRead4016", "OpRead4017", "OpRead4016", "OpRead4017", "OpWait", "OpPalette", "OpMask", "OpNametable", "OpWait", "OpStrobe", "OpRead4017", "OpRead4016", "OpPalette", "OpWait", "OpRead4017" }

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

-- A burst of 1-16 reads of Address added into the LFSR state
const function EmitReadBurst(Asm: Assembler.Assembler, Name: string, Address: number)
	Label(Asm, Name)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xA8, 0xC8) -- AND #$0F, TAY, INY
	Label(Asm, `{Name}Loop`)
	Emit(Asm, 0xAD, Address % 0x100, Address // 0x100, 0x65, 0x01, 0x85, 0x01, 0x88) -- LDA addr, ADC $01, STA $01, DEY
	EmitBranch(Asm, 0xD0, `{Name}Loop`)
	Emit(Asm, 0x60) -- RTS
end

const function MakeInputRom(Seed: number): buffer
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

	Label(Asm, "Loop")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xAA) -- AND #$0F, TAX
	EmitAbsolute(Asm, 0xBD, "OperationLow") -- LDA OperationLow,X
	Emit(Asm, 0x85, 0x14)
	EmitAbsolute(Asm, 0xBD, "OperationHigh") -- LDA OperationHigh,X
	Emit(Asm, 0x85, 0x15)
	EmitAbsolute(Asm, 0x20, "Dispatch")
	EmitAbsolute(Asm, 0x4C, "Loop")

	Label(Asm, "Dispatch")
	Emit(Asm, 0x6C, 0x14, 0x00) -- JMP ($0014)

	-- Strobe high, then a random bit 0 (strobe sometimes left high)
	Label(Asm, "OpStrobe")
	Emit(Asm, 0xA9, 0x01, 0x8D, 0x16, 0x40) -- LDA #1, STA $4016
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x01) -- AND #1
	Emit(Asm, 0x8D, 0x16, 0x40, 0x60) -- STA $4016, RTS

	EmitReadBurst(Asm, "OpRead4016", 0x4016)
	EmitReadBurst(Asm, "OpRead4017", 0x4017)

	-- 5 * (1-256) cycles
	Label(Asm, "OpWait")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA8) -- TAY
	Label(Asm, "OpWaitLoop")
	Emit(Asm, 0x88) -- DEY
	EmitBranch(Asm, 0xD0, "OpWaitLoop")
	Emit(Asm, 0x60) -- RTS

	Label(Asm, "OpPalette")
	Emit(Asm, 0xA9, 0x3F, 0x8D, 0x06, 0x20) -- $2006 = $3F
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x8D, 0x06, 0x20) -- $2006 = random & $1F
	Emit(Asm, 0xA5, 0x01, 0x8D, 0x07, 0x20, 0x60) -- LDA $01, STA $2007, RTS

	-- Rendering on, random grayscale and emphasis
	Label(Asm, "OpMask")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0xE1, 0x09, 0x1E, 0x8D, 0x01, 0x20, 0x60) -- AND #$E1, ORA #$1E, STA $2001, RTS

	Label(Asm, "OpNametable")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03, 0x09, 0x20, 0x8D, 0x06, 0x20) -- $2006 = $20 | random & 3
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x06, 0x20) -- $2006 = random
	Emit(Asm, 0xA5, 0x01, 0x8D, 0x07, 0x20, 0x60) -- LDA $01, STA $2007, RTS

	Label(Asm, "Nmi")
	Emit(Asm, 0xE6, 0x17, 0x40) -- INC $17, RTI

	Label(Asm, "Irq")
	Emit(Asm, 0x40) -- RTI

	Assembler.EmitRandom(Asm)

	Label(Asm, "OperationLow")
	for _, Name in Operations do
		Assembler.EmitByte(Asm, Name, false)
	end
	Label(Asm, "OperationHigh")
	for _, Name in Operations do
		Assembler.EmitByte(Asm, Name, true)
	end

	const Program = Assembler.Finish(Asm)
	const Rom = buffer.create(16 + PrgSize)
	buffer.writestring(Rom, 0, "NES\26")
	buffer.writeu8(Rom, 4, PrgSize // 0x4000)
	buffer.writeu8(Rom, 5, 0) -- CHR RAM
	buffer.copy(Rom, 16, Program)
	for Offset = buffer.len(Program), PrgSize - 7 do
		buffer.writeu8(Rom, 16 + Offset, Assembler.Filler(Offset, Seed))
	end
	buffer.writeu16(Rom, 16 + PrgSize - 6, Asm.Labels.Nmi)
	buffer.writeu16(Rom, 16 + PrgSize - 4, Asm.Labels.Reset)
	buffer.writeu16(Rom, 16 + PrgSize - 2, Asm.Labels.Irq)
	return Rom
end

return MakeInputRom
