--!optimize 2

--[[
	Builds a synthetic NES 2.0 ROM with an EPSM (YMF288) for differential checks against MesenCE.

	The program (NROM, assembled for $C000) first sets up one FM channel, the SSG, an ADPCM-A channel and
	both OPN timers so that all of them sound at once, then loops over random operations driven by a 16-bit
	LFSR: operator, channel and key-on writes to the FM engine (both register banks, $401C-$401F), SSG,
	ADPCM-A and timer writes, raw writes to random ports, the $4016 write protocol (from RAM, where the bytes
	that follow each write are random, since they drive the open bus values the protocol samples) and delays.
	The IRQ handler acknowledges the OPN timer flags with a random mode write, so timer IRQs steer the
	program's timing.
]]

const Assembler = require("./Assembler")
const MakeRom = require("./MakeRom")

const Emit = Assembler.Emit
const Label = Assembler.Label
const EmitAbsolute = Assembler.EmitAbsolute
const EmitBranch = Assembler.EmitBranch
const EmitByte = Assembler.EmitByte

const Origin = 0xC000
const PrgSize = 0x8000
const BlockSize = 0x4000
const AdpcmRomSize = 0x2000

-- The RAM stub of the $4016 protocol: the byte operands that vary are marked
const StubAddress = 0x0300
const StubBytes = {
	0xA9, 0x02, -- LDA #(random | 2)
	0x8D, 0x16, 0x40, -- STA $4016
	0x80, 0x00, -- NOP #random
	0xA9, 0x00, -- LDA #(random & $FD)
	0x8D, 0x16, 0x40, -- STA $4016
	0x80, 0x00, -- NOP #random
	0x60, -- RTS
}

-- Operations chosen by the main loop (a duplicated entry has twice the weight)
const Operations = {
	"OpFmOperator", "OpFmOperator", "OpFmOperator", "OpFmChannel",
	"OpFmChannel", "OpKeyOn", "OpKeyOn", "OpKeyOn",
	"OpKeyOnAll", "OpKeyOnAll", "OpSsg", "OpSsg",
	"OpTotalLevel", "OpTotalLevel", "OpTotalLevel", "OpFastAttack",
	"OpFastAttack", "OpAdpcmKey", "OpAdpcmKey", "OpAdpcmRegister",
	"OpAdpcmRegister", "OpTimerEnable", "OpTimerEnable", "OpTimerRegister",
	"OpTimerRegister", "OpRaw", "Op4016", "Op4016",
	"OpDelay", "OpLfo", "OpSsgEg", "OpSsgEg",
}

-- Registers the timer operation picks from ($110 is the upper bank's flag control)
const TimerRegisters = { 0x24, 0x25, 0x26, 0x27, 0x29, 0x27, 0x10, 0x2D }

-- Writes Value to register Reg of bank Bank (0 lower, 1 upper) through OpnWrite
const function EmitWrite(Asm: Assembler.Assembler, Reg: number, Value: number, Bank: number)
	Emit(Asm, 0xA9, Reg, 0x85, 0x10) -- LDA #reg, STA $10
	Emit(Asm, 0xA9, Value, 0x85, 0x11) -- LDA #value, STA $11
	Emit(Asm, 0xA2, Bank * 2) -- LDX #port offset
	EmitAbsolute(Asm, 0x20, "OpnWrite")
end

-- The value $11 = random
const function EmitRandomValue(Asm: Assembler.Assembler)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x85, 0x11) -- STA $11
end

-- X = a random bank's port offset (0 or 2); call it last, Random clobbers X
const function EmitRandomBank(Asm: Assembler.Assembler)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x01, 0x0A, 0xAA) -- AND #1, ASL A, TAX
end

const function AssembleProgram(Seed: number): (buffer, number, number, number)
	const Asm = Assembler.New(Origin)

	Label(Asm, "Reset")
	Emit(Asm, 0x78, 0xD8, 0xA2, 0xFF, 0x9A) -- SEI, CLD, LDX #$FF, TXS
	Emit(Asm, 0xA9, 0x40, 0x8D, 0x17, 0x40) -- LDA #$40, STA $4017 (no APU frame IRQ)
	Assembler.EmitSeed(Asm, Seed)
	Emit(Asm, 0xA9, 0x00, 0x8D, 0x00, 0x20, 0x8D, 0x01, 0x20) -- LDA #0, STA $2000, STA $2001

	-- The $4016 stub into RAM
	for Index, Byte in StubBytes do
		Emit(Asm, 0xA9, Byte, 0x8D, (StubAddress + Index - 1) % 0x100, (StubAddress + Index - 1) // 0x100)
	end

	-- Timers: A short, B shorter-than-default, both loading with their flags enabled
	EmitWrite(Asm, 0x24, 0xF0, 0)
	EmitWrite(Asm, 0x25, 0x01, 0)
	EmitWrite(Asm, 0x26, 0xE0, 0)
	EmitWrite(Asm, 0x27, 0x3F, 0)

	-- FM channel 1 (algorithm 4, feedback 5, both speakers), all four operators fast and loud, then key on
	EmitWrite(Asm, 0xB0, 0x2C, 0)
	EmitWrite(Asm, 0xB4, 0xC0, 0)
	for Operator = 0, 3 do
		EmitWrite(Asm, 0x30 + Operator * 4, 0x11 + Operator, 0) -- DT/MUL
		EmitWrite(Asm, 0x40 + Operator * 4, 0x10 + Operator * 3, 0) -- TL
		EmitWrite(Asm, 0x50 + Operator * 4, 0x1F, 0) -- KS/AR
		EmitWrite(Asm, 0x60 + Operator * 4, 0x88, 0) -- AM/DR
		EmitWrite(Asm, 0x70 + Operator * 4, 0x04, 0) -- SR
		EmitWrite(Asm, 0x80 + Operator * 4, 0x35, 0) -- SL/RR
	end
	EmitWrite(Asm, 0xA4, 0x22, 0)
	EmitWrite(Asm, 0xA0, 0x69, 0)
	EmitWrite(Asm, 0x28, 0xF0, 0)

	-- SSG: channel A as a tone, channel B as noise
	EmitWrite(Asm, 0x00, 0x40, 0)
	EmitWrite(Asm, 0x01, 0x01, 0)
	EmitWrite(Asm, 0x06, 0x0A, 0)
	EmitWrite(Asm, 0x07, 0x2E, 0)
	EmitWrite(Asm, 0x08, 0x0F, 0)
	EmitWrite(Asm, 0x09, 0x0C, 0)

	-- ADPCM-A: channel 1 on, full total level, both speakers
	EmitWrite(Asm, 0x11, 0x3F, 0)
	EmitWrite(Asm, 0x18, 0xDF, 0)
	EmitWrite(Asm, 0x1B, 0xDA, 0)
	EmitWrite(Asm, 0x10, 0x09, 0)

	Emit(Asm, 0x58) -- CLI

	-- Main loop: a random operation through the table
	Label(Asm, "Main")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0xAA) -- AND #$1F, TAX
	EmitAbsolute(Asm, 0xBD, "OperationLow") -- LDA OperationLow,X
	Emit(Asm, 0x85, 0x14) -- STA $14
	EmitAbsolute(Asm, 0xBD, "OperationHigh") -- LDA OperationHigh,X
	Emit(Asm, 0x85, 0x15, 0x6C, 0x14, 0x00) -- STA $15, JMP ($0014)

	-- FM operator registers $30-$AF
	Label(Asm, "OpFmOperator")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x7F, 0x18, 0x69, 0x30, 0x85, 0x10) -- AND #$7F, CLC, ADC #$30, STA $10
	EmitAbsolute(Asm, 0x4C, "WriteRandomBank")

	-- FM channel registers $A0-$BF
	Label(Asm, "OpFmChannel")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x09, 0xA0, 0x85, 0x10) -- AND #$1F, ORA #$A0, STA $10
	EmitAbsolute(Asm, 0x4C, "WriteRandomBank")

	-- Operator total levels $40-$4F, mostly loud so the operators are audible
	Label(Asm, "OpTotalLevel")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x40, 0x85, 0x10) -- AND #$0F, ORA #$40, STA $10
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x1F, 0x85, 0x11) -- AND #$1F, STA $11
	EmitRandomBank(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Fast operator attack rates $50-$5F
	Label(Asm, "OpFastAttack")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x50, 0x85, 0x10) -- AND #$0F, ORA #$50, STA $10
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x18, 0x85, 0x11) -- ORA #$18, STA $11
	EmitRandomBank(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Key on of all four operators of a random channel
	Label(Asm, "OpKeyOnAll")
	Emit(Asm, 0xA9, 0x28, 0x85, 0x10) -- LDA #$28, STA $10
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0x09, 0xF0, 0x85, 0x11, 0xA2, 0x00) -- AND #7, ORA #$F0, STA $11, LDX #0
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- LFO control ($22)
	Label(Asm, "OpLfo")
	Emit(Asm, 0xA9, 0x22, 0x85, 0x10, 0xA2, 0x00) -- LDA #$22, STA $10, LDX #0
	EmitRandomValue(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Operator SSG-EG registers $90-$9F
	Label(Asm, "OpSsgEg")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x90, 0x85, 0x10) -- AND #$0F, ORA #$90, STA $10
	EmitAbsolute(Asm, 0x4C, "WriteRandomBank")

	-- Key on/off ($28) in the lower bank
	Label(Asm, "OpKeyOn")
	Emit(Asm, 0xA9, 0x28, 0x85, 0x10, 0xA2, 0x00) -- LDA #$28, STA $10, LDX #0
	EmitRandomValue(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- SSG registers $00-$0F
	Label(Asm, "OpSsg")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x85, 0x10, 0xA2, 0x00) -- AND #$0F, STA $10, LDX #0
	EmitRandomValue(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- ADPCM-A key on (never a dump)
	Label(Asm, "OpAdpcmKey")
	Emit(Asm, 0xA9, 0x10, 0x85, 0x10, 0xA2, 0x00) -- LDA #$10, STA $10, LDX #0
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x3F, 0x85, 0x11) -- AND #$3F, STA $11
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- ADPCM-A registers $10-$1F
	Label(Asm, "OpAdpcmRegister")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x10, 0x85, 0x10, 0xA2, 0x00) -- AND #$0F, ORA #$10, STA $10, LDX #0
	EmitRandomValue(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Timer mode: both timers loading and their flags enabled, random flag resets
	Label(Asm, "OpTimerEnable")
	Emit(Asm, 0xA9, 0x27, 0x85, 0x10, 0xA2, 0x00) -- LDA #$27, STA $10, LDX #0
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x0F, 0x29, 0x3F, 0x85, 0x11) -- ORA #$0F, AND #$3F, STA $11
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Timer and IRQ registers
	Label(Asm, "OpTimerRegister")
	EmitRandomValue(Asm)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x07, 0xAA) -- AND #7, TAX
	EmitAbsolute(Asm, 0xBD, "TimerRegisters") -- LDA TimerRegisters,X
	Emit(Asm, 0x85, 0x10, 0xA2, 0x00) -- STA $10, LDX #0
	-- Register $10 of the table means $110 in the upper bank
	Emit(Asm, 0xC9, 0x10) -- CMP #$10
	EmitBranch(Asm, 0xD0, "TimerBank")
	Emit(Asm, 0xA2, 0x02) -- LDX #2
	Label(Asm, "TimerBank")
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Random registers to random ports (the address and the data go to independent ports)
	Label(Asm, "OpRaw")
	for _ = 1, 2 do
		EmitRandomValue(Asm)
		EmitAbsolute(Asm, 0x20, "Random")
		Emit(Asm, 0x29, 0x03, 0xAA) -- AND #3, TAX
		Emit(Asm, 0xA5, 0x11, 0x9D, 0x1C, 0x40) -- LDA $11, STA $401C,X
	end
	EmitAbsolute(Asm, 0x4C, "Main")

	-- The $4016 write protocol: patch the stub's random bytes and run it
	Label(Asm, "Op4016")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x09, 0x02) -- ORA #2
	Emit(Asm, 0x8D, (StubAddress + 1) % 0x100, (StubAddress + 1) // 0x100)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, (StubAddress + 6) % 0x100, (StubAddress + 6) // 0x100)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0xFD) -- AND #$FD
	Emit(Asm, 0x8D, (StubAddress + 8) % 0x100, (StubAddress + 8) // 0x100)
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x8D, (StubAddress + 13) % 0x100, (StubAddress + 13) // 0x100)
	Emit(Asm, 0x20, StubAddress % 0x100, StubAddress // 0x100) -- JSR stub
	EmitAbsolute(Asm, 0x4C, "Main")

	-- A busy loop of random length
	Label(Asm, "OpDelay")
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0xAA) -- TAX
	Label(Asm, "DelayLoop")
	Emit(Asm, 0xCA) -- DEX
	EmitBranch(Asm, 0xD0, "DelayLoop")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- $10 = register, a random value and a random bank
	Label(Asm, "WriteRandomBank")
	EmitRandomValue(Asm)
	EmitRandomBank(Asm)
	EmitAbsolute(Asm, 0x20, "OpnWrite")
	EmitAbsolute(Asm, 0x4C, "Main")

	-- Register $10 (address port) and value $11 (data port) of the bank at port offset X
	Label(Asm, "OpnWrite")
	Emit(Asm, 0xA5, 0x10, 0x9D, 0x1C, 0x40) -- LDA $10, STA $401C,X
	Emit(Asm, 0xA5, 0x11, 0x9D, 0x1D, 0x40, 0x60) -- LDA $11, STA $401D,X, RTS

	Assembler.EmitRandom(Asm)

	Label(Asm, "Nmi")
	Emit(Asm, 0x40) -- RTI

	-- Acknowledges the timer flags with a random mode write (which also reloads or stops the timers)
	Label(Asm, "Irq")
	Emit(Asm, 0x48, 0x8A, 0x48) -- PHA, TXA, PHA
	Emit(Asm, 0xA9, 0x27, 0x8D, 0x1C, 0x40) -- LDA #$27, STA $401C
	EmitAbsolute(Asm, 0x20, "Random")
	Emit(Asm, 0x29, 0x0F, 0x09, 0x30, 0x8D, 0x1D, 0x40) -- AND #$0F, ORA #$30, STA $401D
	Emit(Asm, 0x68, 0xAA, 0x68, 0x40) -- PLA, TAX, PLA, RTI

	Label(Asm, "OperationLow")
	for _, Name in Operations do
		EmitByte(Asm, Name, false)
	end
	Label(Asm, "OperationHigh")
	for _, Name in Operations do
		EmitByte(Asm, Name, true)
	end
	Label(Asm, "TimerRegisters")
	for _, Register in TimerRegisters do
		Emit(Asm, Register)
	end

	const Program = Assembler.Finish(Asm)
	return Program, Asm.Labels.Nmi, Asm.Labels.Reset, Asm.Labels.Irq
end

-- The ROM: NES 2.0 NROM with the EPSM flag (console type 3, extended type 4)
const function Make(Seed: number): buffer
	const Program, NmiVector, ResetVector, IrqVector = AssembleProgram(Seed)
	const Rom = MakeRom.Build({
		MapperId = 0,
		SubMapperId = 0,
		PrgSize = PrgSize,
		ChrRomSize = 0x2000,
		ChrRamSize = 0,
		HasBattery = false,
		Vertical = false,
		Seed = Seed,
	}, Program, NmiVector, ResetVector, IrqVector, BlockSize)
	buffer.writeu8(Rom, 7, buffer.readu8(Rom, 7) + 0x03)
	buffer.writeu8(Rom, 13, 0x04)
	return Rom
end

-- Random ADPCM-A sample ROM
const function MakeAdpcmRom(Seed: number): buffer
	const Rom = buffer.create(AdpcmRomSize)
	for Position = 0, AdpcmRomSize - 1 do
		buffer.writeu8(Rom, Position, Assembler.Filler(Position + 0x2000000, Seed))
	end
	return Rom
end

return {
	Make = Make,
	MakeAdpcmRom = MakeAdpcmRom,
}
