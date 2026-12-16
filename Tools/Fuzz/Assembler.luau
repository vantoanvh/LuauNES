--!optimize 2

--[[
	A minimal 6502 assembler for the synthetic test programs: raw bytes, labels, and label operands (16-bit
	absolute, relative branch, or one byte of an address as an immediate) resolved once the program is
	complete.
]]

-- Fixup kinds
const Absolute = 0
const Relative = 1
const LowByte = 2
const HighByte = 3

export type Assembler = {
	Origin: number,
	Bytes: { number },
	Labels: { [string]: number },
	Fixups: { { Position: number, Label: string, Kind: number } },
}

const function New(Origin: number): Assembler
	return { Origin = Origin, Bytes = {}, Labels = {}, Fixups = {} }
end

const function Emit(Asm: Assembler, ...: number)
	for Index = 1, select("#", ...) do
		table.insert(Asm.Bytes, (select(Index, ...)))
	end
end

const function Label(Asm: Assembler, Name: string)
	Asm.Labels[Name] = Asm.Origin + #Asm.Bytes
end

-- Opcode with a 16-bit absolute label operand (JSR/JMP)
const function EmitAbsolute(Asm: Assembler, Opcode: number, Name: string)
	Emit(Asm, Opcode)
	table.insert(Asm.Fixups, { Position = #Asm.Bytes + 1, Label = Name, Kind = Absolute })
	Emit(Asm, 0, 0)
end

-- Branch with a relative label operand
const function EmitBranch(Asm: Assembler, Opcode: number, Name: string)
	Emit(Asm, Opcode)
	table.insert(Asm.Fixups, { Position = #Asm.Bytes + 1, Label = Name, Kind = Relative })
	Emit(Asm, 0)
end

-- A data byte holding the low (or high) byte of a label's address
const function EmitByte(Asm: Assembler, Name: string, High: boolean)
	table.insert(Asm.Fixups, { Position = #Asm.Bytes + 1, Label = Name, Kind = if High then HighByte else LowByte })
	Emit(Asm, 0)
end

-- Opcode with an immediate operand holding the low (or high) byte of a label's address
const function EmitImmediate(Asm: Assembler, Opcode: number, Name: string, High: boolean)
	Emit(Asm, Opcode)
	EmitByte(Asm, Name, High)
end

-- Resolves the fixups and returns the program bytes
const function Finish(Asm: Assembler): buffer
	for _, Fixup in Asm.Fixups do
		const Target = Asm.Labels[Fixup.Label] or error(`unknown label {Fixup.Label}`)
		if Fixup.Kind == Relative then
			const Offset = Target - (Asm.Origin + Fixup.Position)
			assert(Offset >= -128 and Offset <= 127, `branch to {Fixup.Label} out of range`)
			Asm.Bytes[Fixup.Position] = Offset % 0x100
		elseif Fixup.Kind == LowByte then
			Asm.Bytes[Fixup.Position] = Target % 0x100
		elseif Fixup.Kind == HighByte then
			Asm.Bytes[Fixup.Position] = Target // 0x100
		else
			Asm.Bytes[Fixup.Position] = Target % 0x100
			Asm.Bytes[Fixup.Position + 1] = Target // 0x100
		end
	end

	const Program = buffer.create(#Asm.Bytes)
	for Index, Byte in Asm.Bytes do
		buffer.writeu8(Program, Index - 1, Byte)
	end
	return Program
end

-- 16-bit Galois LFSR (taps $B400) at $00/$01 stepped 8 times, so consecutive bytes are not shifted copies of
-- each other; emits the subroutine "Random", which returns the low byte in A (clobbers X)
const function EmitRandom(Asm: Assembler)
	Label(Asm, "Random")
	Emit(Asm, 0xA2, 0x08) -- LDX #8
	Label(Asm, "RandomStep")
	Emit(Asm, 0x46, 0x01, 0x66, 0x00) -- LSR $01, ROR $00
	EmitBranch(Asm, 0x90, "RandomNext")
	Emit(Asm, 0xA5, 0x01, 0x49, 0xB4, 0x85, 0x01) -- LDA $01, EOR #$B4, STA $01
	Label(Asm, "RandomNext")
	Emit(Asm, 0xCA) -- DEX
	EmitBranch(Asm, 0xD0, "RandomStep")
	Emit(Asm, 0xA5, 0x00, 0x60) -- LDA $00, RTS
end

-- Seeds the LFSR (kept odd so it never sticks at 0)
const function EmitSeed(Asm: Assembler, Seed: number)
	Emit(Asm, 0xA9, Seed % 0x100 + (if Seed % 2 == 0 then 1 else 0), 0x85, 0x00) -- LDA #seed (odd), STA $00
	Emit(Asm, 0xA9, Seed // 0x100 % 0x100, 0x85, 0x01) -- LDA #seed, STA $01
end

-- Deterministic filler byte (xorshift of position and seed)
const function Filler(Position: number, Seed: number): number
	local Value = (Position * 2654435761 + Seed * 40503 + 12345) % 0x100000000
	Value = bit32.bxor(Value, bit32.rshift(Value, 13))
	Value = (Value * 1597334677) % 0x100000000
	return bit32.bxor(Value, bit32.rshift(Value, 16)) % 0x100
end

return {
	New = New,
	Emit = Emit,
	Label = Label,
	EmitAbsolute = EmitAbsolute,
	EmitBranch = EmitBranch,
	EmitByte = EmitByte,
	EmitImmediate = EmitImmediate,
	Finish = Finish,
	EmitRandom = EmitRandom,
	EmitSeed = EmitSeed,
	Filler = Filler,
}
