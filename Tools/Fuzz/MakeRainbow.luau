--!optimize 2

--[[
	Builds a synthetic Rainbow (mapper 682) ROM for differential checks against MesenCE, which the generic
	ROM (Tools/Fuzz/MakeRom.luau) cannot exercise: its random writes rarely reach Rainbow's registers and
	soon map RAM over the program.

	Every 4 KB of PRG holds the same 6502 program (assembled for $F000, any 4 KB bank works). It loops over
	random operations driven by the LFSR: writes to a table of Rainbow registers (high PRG banks stay in
	ROM, CHR modes stay 0-4, window banks inside FPGA RAM), reads of status/data registers, $4011, FPGA
	RAM, OAM code and PRG mixed into the LFSR, PPU traffic (including $2003/$2004, which Rainbow snoops),
	RAM writes (OAM DMA source, FPGA RAM, $6000-$7FFF), PRG flash command sequences (byte program and
	unlock bypass into $8800-$880F, software ID reads from a routine copied to RAM with NMI and IRQ off) and
	CHR flash sequences through $2006/$2007 with rendering off (program, software ID, exit, rarely erase).
	CPU cycle IRQ periods are $400-$7FF cycles, so the handler cannot starve the main loop. NMI runs OAM DMA
	from $0200; IRQ acknowledges both IRQ sources and makes a register write. The NMI/IRQ vector overrides
	point at variants of the handlers (OAM DMA from $0300, the LFSR changed first).
]]

const Assembler = require("./Assembler")
const MakeRom = require("./MakeRom")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch
const EmitByte = Assembler.EmitByte
const EmitImmediate = Assembler.EmitImmediate

const BlockSize = 0x1000
const Origin = 0x10000 - BlockSize
const IdRoutineAddress = 0x0300

-- Register writes (64): address, AND mask, OR mask of the random value
const RegisterWrites = {
	{ 0x4100, 0x87, 0x00 }, { 0x4106, 0xFF, 0x00 }, { 0x4107, 0xFF, 0x00 }, { 0x4116, 0xFF, 0x00 },
	{ 0x4117, 0xFF, 0x00 }, { 0x4108, 0x7F, 0x00 }, { 0x410C, 0x7F, 0x00 }, { 0x410E, 0x7F, 0x00 },
	{ 0x410F, 0x7F, 0x00 }, { 0x4118, 0xFF, 0x00 }, { 0x411C, 0xFF, 0x00 }, { 0x411F, 0xFF, 0x00 },
	{ 0x4115, 0xFF, 0x00 }, { 0x4120, 0xF3, 0x00 }, { 0x4120, 0xF0, 0x04 }, { 0x4121, 0xFF, 0x00 },
	{ 0x4124, 0xFF, 0x00 }, { 0x4125, 0xFF, 0x00 }, { 0x4126, 0xFF, 0x00 }, { 0x4128, 0xFF, 0x00 },
	{ 0x412A, 0xFF, 0x00 }, { 0x412B, 0xFF, 0x00 }, { 0x412C, 0xFF, 0x00 }, { 0x412D, 0xFF, 0x00 },
	{ 0x412E, 0x07, 0x00 }, { 0x412F, 0xFF, 0x00 }, { 0x4130, 0xFF, 0x00 }, { 0x4140, 0xFF, 0x00 },
	{ 0x4241, 0xFF, 0x00 }, { 0x4147, 0xFF, 0x00 }, { 0x4150, 0xFF, 0x00 }, { 0x4151, 0xFF, 0x00 },
	{ 0x4152, 0xFF, 0x00 }, { 0x4153, 0xFF, 0x00 }, { 0x4157, 0xFF, 0x00 }, { 0x4158, 0x03, 0x04 },
	{ 0x4159, 0xFF, 0x00 }, { 0x415A, 0xFF, 0x00 }, { 0x415B, 0xFF, 0x00 }, { 0x415C, 0xFF, 0x00 },
	{ 0x415D, 0xFF, 0x00 }, { 0x415E, 0xFF, 0x00 }, { 0x415F, 0xFF, 0x00 }, { 0x4190, 0xFF, 0x00 },
	{ 0x416B, 0x03, 0x00 }, { 0x4170, 0xFF, 0x00 }, { 0x4171, 0xFF, 0x00 }, { 0x4172, 0xFF, 0x00 },
	{ 0x4173, 0xFF, 0x00 }, { 0x4174, 0xFF, 0x00 }, { 0x4175, 0xFF, 0x00 }, { 0x41A0, 0xFF, 0x00 },
	{ 0x41A1, 0xFF, 0x00 }, { 0x41A2, 0xFF, 0x00 }, { 0x41A5, 0xFF, 0x00 }, { 0x41A6, 0xFF, 0x00 },
	{ 0x41A8, 0xFF, 0x00 }, { 0x41A9, 0xFF, 0x00 }, { 0x41AA, 0xFF, 0x00 }, { 0x4200, 0xFF, 0x00 },
	{ 0x41A3, 0xFF, 0x00 }, { 0x4240, 0xFF, 0x00 }, { 0x4243, 0xFF, 0x00 }, { 0x2000, 0xFF, 0x80 },
}

-- Reads (32): address and the mask of the random Y offset
const Reads = {
	{ 0x4100, 0x00 }, { 0x4120, 0x00 }, { 0x412A, 0x03 }, { 0x412F, 0x00 },
	{ 0x4150, 0x00 }, { 0x4151, 0x00 }, { 0x4154, 0x00 }, { 0x4157, 0x00 },
	{ 0x415F, 0x00 }, { 0x415F, 0x00 }, { 0x4160, 0x00 }, { 0x4161, 0x00 },
	{ 0x4280, 0x7F }, { 0x4280, 0x03 }, { 0x4011, 0x00 }, { 0x4011, 0x00 },
	{ 0x4190, 0x03 }, { 0x4800, 0xFF }, { 0x4F00, 0xFF }, { 0x5000, 0xFF },
	{ 0x5F00, 0xFF }, { 0x6000, 0xFF }, { 0x7000, 0xFF }, { 0x7F00, 0xFF },
	{ 0x8800, 0x0F }, { 0x8800, 0x0F }, { 0xA800, 0x0F }, { 0xC800, 0x0F },
	{ 0xE800, 0x0F }, { 0xFFFA, 0x01 }, { 0x412A, 0x03 }, { 0x4192, 0x00 },
}

-- Main-loop operations (16 slots)
const Operations = {
	"OpRegister", "OpRegister", "OpRegister", "OpRegister", "OpRegister", "OpRegister", "OpRegister", "OpRead",
	"OpRead", "OpRead", "OpPpu", "OpPpu", "OpRam", "OpRam", "OpFlashPrg", "OpFlashChr",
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

-- Software ID reads of the PRG flash, run from RAM (PRG ROM reads return the ID meanwhile); position
-- independent, NMI and IRQ off
const function EmitIdRoutine(Asm: Assembler.Assembler)
	Label(Asm, "IdRoutine")
	Emit(Asm, 0x78, 0xA9, 0x00, 0x8D, 0x00, 0x20) -- SEI, LDA #0, STA $2000
	Emit(Asm, 0xA9, 0xAA, 0x8D, 0xAA, 0x8A) -- $8AAA = $AA
	Emit(Asm, 0xA9, 0x55, 0x8D, 0x55, 0x85) -- $8555 = $55
	Emit(Asm, 0xA9, 0x90, 0x8D, 0xAA, 0x8A) -- $8AAA = $90 (software ID)
	Emit(Asm, 0xAD, 0x00, 0x80, 0x45, 0x00, 0x85, 0x00) -- LDA $8000, EOR $00, STA $00
	Emit(Asm, 0xAD, 0x02, 0x80, 0x45, 0x01, 0x85, 0x01) -- LDA $8002, EOR $01, STA $01
	Emit(Asm, 0xAD, 0x1C, 0x90, 0x45, 0x00, 0x85, 0x00) -- LDA $901C, EOR $00, STA $00
	Emit(Asm, 0xAD, 0x1E, 0xC0, 0x45, 0x01, 0x85, 0x01) -- LDA $C01E, EOR $01, STA $01
	Emit(Asm, 0xAD, 0x00, 0x70, 0x45, 0x00, 0x85, 0x00) -- LDA $7000, EOR $00, STA $00
	Emit(Asm, 0xA9, 0x90, 0x8D, 0x00, 0x83, 0xA9, 0x00, 0x8D, 0x00, 0x83) -- unlock bypass reset ($90, $00)
	Emit(Asm, 0xA9, 0xF0, 0x8D, 0x00, 0x83) -- software ID exit
	Emit(Asm, 0xA5, 0x00, 0x09, 0x01, 0x85, 0x00) -- keep the LFSR odd
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20, 0x58, 0x60) -- LDA #$80, STA $2000, CLI, RTS
	Label(Asm, "IdRoutineEnd")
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

	-- Copy the software ID routine to RAM (its length is patched in below)
	Emit(Asm, 0xA2)
	const LengthPosition = #Asm.Bytes + 1
	Emit(Asm, 0)
	Label(Asm, "CopyLoop")
	EmitAbsolute(Asm, 0xBD, "IdRoutine") -- LDA IdRoutine,X
	Emit(Asm, 0x9D, IdRoutineAddress % 0x100, IdRoutineAddress // 0x100) -- STA $0300,X
	Emit(Asm, 0xCA) -- DEX
	EmitBranch(Asm, 0x10, "CopyLoop")

	-- Vector overrides point at the handler variants
	EmitImmediate(Asm, 0xA9, "NmiOverride", true)
	Emit(Asm, 0x8D, 0x6C, 0x41)
	EmitImmediate(Asm, 0xA9, "NmiOverride", false)
	Emit(Asm, 0x8D, 0x6D, 0x41)
	EmitImmediate(Asm, 0xA9, "IrqOverride", true)
	Emit(Asm, 0x8D, 0x6E, 0x41)
	EmitImmediate(Asm, 0xA9, "IrqOverride", false)
	Emit(Asm, 0x8D, 0x6F, 0x41)
	Emit(Asm, 0xA9, 0x80, 0x8D, 0x00, 0x20) -- NMI on
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- rendering on
	Emit(Asm, 0x58) -- CLI

	Label(Asm, "Main")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xAA) -- AND #$0F, TAX
	EmitAbsolute(Asm, 0xBD, "OperationLow")
	Emit(Asm, 0x85, 0x14)
	EmitAbsolute(Asm, 0xBD, "OperationHigh")
	Emit(Asm, 0x85, 0x15)
	Emit(Asm, 0x6C, 0x14, 0x00) -- JMP ($0014)

	Label(Asm, "OpRegister")
	EmitAbsolute(Asm, 0x20, "WriteRegister")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- A random value (masked) to a random table register
	Label(Asm, "WriteRegister")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0xAA) -- AND #$3F, TAX
	EmitAbsolute(Asm, 0xBD, "RegisterLow")
	Emit(Asm, 0x85, 0x10)
	EmitAbsolute(Asm, 0xBD, "RegisterHigh")
	Emit(Asm, 0x85, 0x11)
	Emit(Asm, 0xA5, 0x12)
	EmitAbsolute(Asm, 0x3D, "RegisterAnd") -- AND abs,X
	EmitAbsolute(Asm, 0x1D, "RegisterOr") -- ORA abs,X
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10, 0x60) -- LDY #0, STA ($10),Y, RTS

	-- A table read (plus a random offset), mixed into the LFSR
	Label(Asm, "OpRead")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0xAA) -- AND #$1F, TAX
	EmitAbsolute(Asm, 0xBD, "ReadLow")
	Emit(Asm, 0x85, 0x10)
	EmitAbsolute(Asm, 0xBD, "ReadHigh")
	Emit(Asm, 0x85, 0x11)
	Emit(Asm, 0xA5, 0x12)
	EmitAbsolute(Asm, 0x3D, "ReadMask")
	Emit(Asm, 0xA8, 0xB1, 0x10) -- TAY, LDA ($10),Y
	Emit(Asm, 0x45, 0x00, 0x09, 0x01, 0x85, 0x00) -- EOR $00, ORA #1, STA $00
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "OpPpu")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03)
	EmitBranch(Asm, 0xF0, "PpuWrite")
	Emit(Asm, 0xC9, 0x01)
	EmitBranch(Asm, 0xF0, "PpuRead")
	Emit(Asm, 0xC9, 0x02)
	EmitBranch(Asm, 0xF0, "PpuOam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x18, 0x8D, 0x01, 0x20) -- $2001 with background and sprites on
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuWrite")
	EmitAbsolute(Asm, 0x20, "SetPpuAddress")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x07, 0x20)
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuRead")
	EmitAbsolute(Asm, 0x20, "SetPpuAddress")
	Emit(Asm, 0xAD, 0x07, 0x20, 0xAD, 0x07, 0x20) -- LDA $2007 (twice)
	Emit(Asm, 0x45, 0x01, 0x85, 0x01) -- EOR $01, STA $01
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PpuOam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x03, 0x20) -- $2003
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x04, 0x20) -- $2004
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x04, 0x20)
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "SetPpuAddress")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0x8D, 0x06, 0x20) -- AND #$3F, STA $2006
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, 0x06, 0x20, 0x60) -- STA $2006, RTS

	-- RAM write: OAM DMA page $02, FPGA RAM $5000-$5FFF or $6000-$7FFF
	Label(Asm, "OpRam")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x10)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03)
	EmitBranch(Asm, 0xF0, "RamOam")
	Emit(Asm, 0xC9, 0x01)
	EmitBranch(Asm, 0xF0, "RamFpga")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x09, 0x60) -- AND #$1F, ORA #$60
	EmitAbsolute(Asm, 0x4C, "RamWrite")
	Label(Asm, "RamOam")
	Emit(Asm, 0xA9, 0x02)
	EmitAbsolute(Asm, 0x4C, "RamWrite")
	Label(Asm, "RamFpga")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x50) -- AND #$0F, ORA #$50
	Label(Asm, "RamWrite")
	Emit(Asm, 0x85, 0x11)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xA0, 0x00, 0x91, 0x10) -- LDY #0, STA ($10),Y
	EmitAbsolute(Asm, 0x4C, "Main")

	-- PRG flash: software ID reads, byte program, unlock bypass program, or a reset write
	Label(Asm, "OpFlashPrg")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03)
	EmitBranch(Asm, 0xF0, "PrgId")
	Emit(Asm, 0xC9, 0x01)
	EmitBranch(Asm, 0xF0, "PrgProgram")
	Emit(Asm, 0xC9, 0x02)
	EmitBranch(Asm, 0xF0, "PrgBypass")
	Emit(Asm, 0xA9, 0xF0, 0x8D, 0x00, 0x83) -- $8300 = $F0
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PrgId")
	Emit(Asm, 0x20, IdRoutineAddress % 0x100, IdRoutineAddress // 0x100) -- JSR $0300
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PrgProgram")
	EmitAbsolute(Asm, 0x20, "PrgUnlock")
	Emit(Asm, 0xA9, 0xA0, 0x8D, 0xAA, 0x8A) -- $8AAA = $A0
	EmitAbsolute(Asm, 0x20, "PrgData")
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PrgBypass")
	EmitAbsolute(Asm, 0x20, "PrgUnlock")
	Emit(Asm, 0xA9, 0x20, 0x8D, 0xAA, 0x8A) -- $8AAA = $20 (unlock bypass)
	Emit(Asm, 0xA9, 0xA0, 0x8D, 0x00, 0x83) -- program command
	EmitAbsolute(Asm, 0x20, "PrgData")
	Emit(Asm, 0xA9, 0x90, 0x8D, 0x00, 0x83, 0xA9, 0x00, 0x8D, 0x00, 0x83) -- unlock bypass reset
	EmitAbsolute(Asm, 0x4C, "Main")

	Label(Asm, "PrgUnlock")
	Emit(Asm, 0xA9, 0xAA, 0x8D, 0xAA, 0x8A, 0xA9, 0x55, 0x8D, 0x55, 0x85, 0x60)

	-- A random byte to $8800-$880F
	Label(Asm, "PrgData")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x12)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0xAA, 0xA5, 0x12) -- AND #$0F, TAX, LDA $12
	Emit(Asm, 0x9D, 0x00, 0x88, 0x60) -- STA $8800,X, RTS

	-- CHR flash through $2006/$2007 with rendering off (1 in 4 times): erase (1/16), program, software ID, exit
	Label(Asm, "OpFlashChr")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x03)
	EmitBranch(Asm, 0xF0, "ChrStart")
	EmitAbsolute(Asm, 0x4C, "Main")
	Label(Asm, "ChrStart")
	Emit(Asm, 0xA9, 0x00, 0x8D, 0x01, 0x20) -- rendering off
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F)
	EmitBranch(Asm, 0xF0, "ChrErase")
	Emit(Asm, 0xC9, 0x06)
	EmitBranch(Asm, 0x90, "ChrProgram")
	Emit(Asm, 0xC9, 0x09)
	EmitBranch(Asm, 0x90, "ChrId")
	Emit(Asm, 0xA9, 0x00, 0x85, 0x12, 0x85, 0x13, 0xA9, 0xF0) -- $0000 = $F0
	EmitAbsolute(Asm, 0x20, "PpuPoke")
	EmitAbsolute(Asm, 0x4C, "ChrDone")

	Label(Asm, "ChrProgram")
	EmitAbsolute(Asm, 0x20, "ChrUnlock")
	Emit(Asm, 0xA9, 0xA0)
	EmitAbsolute(Asm, 0x20, "ChrCommand")
	EmitAbsolute(Asm, 0x20, "Random")
	EmitAbsolute(Asm, 0x20, "ChrRandomPoke")
	EmitAbsolute(Asm, 0x4C, "ChrDone")

	Label(Asm, "ChrId")
	EmitAbsolute(Asm, 0x20, "ChrUnlock")
	Emit(Asm, 0xA9, 0x90)
	EmitAbsolute(Asm, 0x20, "ChrCommand")
	EmitAbsolute(Asm, 0x4C, "ChrDone")

	-- Sector erase, or (1 in 1024) chip erase
	Label(Asm, "ChrErase")
	EmitAbsolute(Asm, 0x20, "ChrUnlock")
	Emit(Asm, 0xA9, 0x80)
	EmitAbsolute(Asm, 0x20, "ChrCommand")
	EmitAbsolute(Asm, 0x20, "ChrUnlock")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F)
	EmitBranch(Asm, 0xD0, "ChrSector")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F)
	EmitBranch(Asm, 0xD0, "ChrSector")
	Emit(Asm, 0xA9, 0x10)
	EmitAbsolute(Asm, 0x20, "ChrCommand")
	EmitAbsolute(Asm, 0x4C, "ChrDone")
	Label(Asm, "ChrSector")
	Emit(Asm, 0xA9, 0x30)
	EmitAbsolute(Asm, 0x20, "ChrRandomPoke")

	Label(Asm, "ChrDone")
	Emit(Asm, 0xA9, 0x1E, 0x8D, 0x01, 0x20) -- rendering on
	EmitAbsolute(Asm, 0x4C, "Main")

	-- $0AAA = $AA, $0555 = $55
	Label(Asm, "ChrUnlock")
	Emit(Asm, 0xA9, 0xAA)
	EmitAbsolute(Asm, 0x20, "ChrCommand")
	Emit(Asm, 0xA9, 0x05, 0x85, 0x13, 0xA9, 0x55, 0x85, 0x12, 0xA9, 0x55)
	EmitAbsolute(Asm, 0x4C, "PpuPoke")

	-- A to $0AAA
	Label(Asm, "ChrCommand")
	Emit(Asm, 0x48, 0xA9, 0x0A, 0x85, 0x13, 0xA9, 0xAA, 0x85, 0x12, 0x68) -- PHA, $13/$12 = $0AAA, PLA
	EmitAbsolute(Asm, 0x4C, "PpuPoke")

	-- A to a random address in $0000-$1FFF
	Label(Asm, "ChrRandomPoke")
	Emit(Asm, 0x48) -- PHA
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x85, 0x13)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x12, 0x68) -- STA $12, PLA

	-- A to PPU address $13:$12
	Label(Asm, "PpuPoke")
	Emit(Asm, 0x48, 0xA5, 0x13, 0x8D, 0x06, 0x20, 0xA5, 0x12, 0x8D, 0x06, 0x20) -- PHA, $2006 = $13, $12
	Emit(Asm, 0x68, 0x8D, 0x07, 0x20, 0x60) -- PLA, STA $2007, RTS

	Assembler.EmitRandom(Asm)

	Label(Asm, "Nmi")
	Emit(Asm, 0x48, 0xAD, 0x02, 0x20) -- PHA, LDA $2002
	Emit(Asm, 0xA9, 0x02, 0x8D, 0x14, 0x40) -- OAM DMA from $0200
	Emit(Asm, 0x68, 0x40) -- PLA, RTI

	Label(Asm, "NmiOverride")
	Emit(Asm, 0x48, 0xAD, 0x02, 0x20) -- PHA, LDA $2002
	Emit(Asm, 0xA9, 0x03, 0x8D, 0x14, 0x40) -- OAM DMA from $0300
	Emit(Asm, 0x68, 0x40) -- PLA, RTI

	Label(Asm, "IrqOverride")
	Emit(Asm, 0x48, 0xA5, 0x00, 0x49, 0x5A, 0x09, 0x01, 0x85, 0x00, 0x68) -- PHA, $00 = ($00 ^ $5A) | 1, PLA

	Label(Asm, "Irq")
	Emit(Asm, 0x48, 0x8A, 0x48, 0x98, 0x48) -- PHA, TXA, PHA, TYA, PHA
	-- Save the main loop's pointer and operands ($10-$13), so the handler's write cannot redirect them
	Emit(Asm, 0xA5, 0x10, 0x48, 0xA5, 0x11, 0x48, 0xA5, 0x12, 0x48, 0xA5, 0x13, 0x48)
	Emit(Asm, 0xAD, 0x51, 0x41, 0x45, 0x01, 0x85, 0x01) -- acknowledge the scanline IRQ ($4151), mixed in
	Emit(Asm, 0xAD, 0x61, 0x41, 0x45, 0x01, 0x85, 0x01) -- IRQ status ($4161), mixed in
	Emit(Asm, 0x8D, 0x5B, 0x41) -- acknowledge the CPU cycle IRQ
	EmitAbsolute(Asm, 0x20, "WriteRegister")
	Emit(Asm, 0x68, 0x85, 0x13, 0x68, 0x85, 0x12, 0x68, 0x85, 0x11, 0x68, 0x85, 0x10)
	Emit(Asm, 0x68, 0xA8, 0x68, 0xAA, 0x68, 0x40) -- PLA, TAY, PLA, TAX, PLA, RTI

	EmitIdRoutine(Asm)

	Label(Asm, "OperationLow")
	for _, Name in Operations do
		EmitByte(Asm, Name, false)
	end
	Label(Asm, "OperationHigh")
	for _, Name in Operations do
		EmitByte(Asm, Name, true)
	end
	EmitTable(Asm, "RegisterLow", Column(RegisterWrites, 1, Low))
	EmitTable(Asm, "RegisterHigh", Column(RegisterWrites, 1, High))
	EmitTable(Asm, "RegisterAnd", Column(RegisterWrites, 2, Same))
	EmitTable(Asm, "RegisterOr", Column(RegisterWrites, 3, Same))
	EmitTable(Asm, "ReadLow", Column(Reads, 1, Low))
	EmitTable(Asm, "ReadHigh", Column(Reads, 1, High))
	EmitTable(Asm, "ReadMask", Column(Reads, 2, Same))

	const IdRoutineLength = Asm.Labels.IdRoutineEnd - Asm.Labels.IdRoutine
	assert(IdRoutineLength <= 0x80, "software ID routine too large")
	Asm.Bytes[LengthPosition] = IdRoutineLength - 1

	const Program = Assembler.Finish(Asm)
	assert(buffer.len(Program) <= 0x800, "program too large")
	return Program, Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

const function MakeRainbow(Spec: MakeRom.Variant): buffer
	const Program, NmiVector, ResetVector, IrqVector = AssembleProgram(Spec.Seed)
	return MakeRom.Build(Spec, Program, NmiVector, ResetVector, IrqVector, BlockSize)
end

return MakeRainbow
