--!optimize 2

--[[
	Per-instruction fast paths for the CPU opcode handlers (used by Tools/Generate/Cpu.luau).

	An opcode handler normally runs each of its bus cycles through MemoryRead/MemoryWrite, which check for a
	slow cycle, move the data and update CycleCount and both open bus latches one cycle at a time. While no slow
	cycle is due (CycleCount + N < SlowCycle) nothing can observe the cycles in between: no PPU/APU/mapper step,
	DMA or interrupt poll runs, so an instruction whose every access is plain (internal RAM, or a PrgDirect page)
	can run all its N remaining cycles at once: the operand bytes are read straight from memory, CycleCount
	advances by N and the open bus latches take the value of the instruction's last access, which is the only
	one anything can see afterwards.

	A fast path commits nothing before it has checked that the whole instruction is plain; otherwise the handler
	continues with the regular code, which runs the instruction cycle by cycle exactly as before.

	Instructions with side effects on the interrupt state (RTI, BRK), the illegal read-modify-write opcodes and
	the rare modes (JMP indirect) have no fast path.
]]

const Fast = {}

const function Shift(Code: string, Levels: number): string
	return (string.gsub(Code, "[^\n]+", string.rep("\t", Levels) .. "%0"))
end

-- Defines the local Value at Address: the byte of internal RAM or a PrgDirect page, -1 for any other address
const function PlainRead(Address: string): string
	return `local Value = -1\nif {Address} < 0x2000 then\n	Value = buffer.readu8(InternalRam, bit32.band({Address}, InternalRamMask))\nelse\n	const DataBase = PrgDirect[{Address} // 0x100]\n	if DataBase >= 0 then\n		Value = buffer.readu8(CartMemory, DataBase + {Address} % 0x100)\n	end\nend`
end

-- The state change that ends a fast instruction: PC past its operand bytes, all cycles counted, and the open
-- buses holding the last bus value
const function Commit(PcAdvance: number, Bus: string): string
	const Counted = `CycleCount = Cycle\nExternalOpenBus = {Bus}\nInternalOpenBus = {Bus}`
	if PcAdvance == 0 then
		return Counted
	end
	return `PC = (Pc + {PcAdvance}) % 0x10000\n{Counted}`
end

const function LogWrite(CycleExpression: string): string
	return `if LogWriteCycles then\n	WriteLogCount += 1\n	WriteLog[WriteLogCount % WriteLogSize + 1] = {CycleExpression}\nend`
end

-- Wraps a body that runs when N cycles fit before the next slow cycle and the instruction bytes are in a
-- PrgDirect page (TwoByte: the operand also must not cross the page)
const function Wrap(N: number, TwoByte: boolean, Body: string): string
	const PageCheck = if TwoByte then " and Pc % 0x100 < 0xFF" else ""
	return `const Cycle = CycleCount + {N}\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0{PageCheck} then\n{Shift(Body, 2)}\n	end\nend`
end

const OperandByte = "buffer.readu8(CartMemory, Base + Pc % 0x100)"
const OperandWord = "buffer.readu16(CartMemory, Base + Pc % 0x100)"

-- Operations on the value read (Value); flags exactly as the regular handlers (and their helper functions)
const AddText = `const Result = A + @V@ + bit32.band(PS, FlagCarry)\nconst Result8 = Result % 0x100\nlocal Flags = bit32.bor(bit32.band(PS, 0x3C), ZeroNegative[Result8])\nif bit32.btest(bit32.band(bit32.bnot(bit32.bxor(A, @V@)), bit32.bxor(A, Result)), 0x80) then\n	Flags = bit32.bor(Flags, FlagOverflow)\nend\nif Result > 0xFF then\n	Flags = bit32.bor(Flags, FlagCarry)\nend\nPS = Flags\nA = Result8`

const function CompareText(Register: string): string
	return `local Flags = bit32.band(PS, 0x7C)\nif {Register} >= Value then\n	Flags = bit32.bor(Flags, FlagCarry)\nend\nif {Register} == Value then\n	Flags = bit32.bor(Flags, FlagZero)\nend\nif bit32.btest({Register} - Value, 0x80) then\n	Flags = bit32.bor(Flags, FlagNegative)\nend\nPS = Flags`
end

const ReadOperations = {
	AND = "A = bit32.band(A, Value)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	EOR = "A = bit32.bxor(A, Value)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	ORA = "A = bit32.bor(A, Value)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	ADC = (string.gsub(AddText, "@V@", "Value")),
	SBC = "const Inverted = bit32.bxor(Value, 0xFF)\n" .. (string.gsub(AddText, "@V@", "Inverted")),
	CPA = CompareText("A"),
	CPX = CompareText("X"),
	CPY = CompareText("Y"),
	LDA = "A = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])",
	LDX = "X = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])",
	LDY = "Y = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])",
	LAX = "X = Value\nA = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])",
	BIT = [[
local Flags = bit32.bor(bit32.band(PS, 0x3D), bit32.band(Value, 0xC0))
if bit32.band(A, Value) == 0 then
	Flags = bit32.bor(Flags, FlagZero)
end
PS = Flags]],
	NOP = "",
}

-- The value stored by a write instruction
const WriteValues = {
	STA = "A",
	STX = "X",
	STY = "Y",
	SAX = "bit32.band(A, X)",
}

-- Read-modify-write operations: from Value, set the flags and define New
const ModifyOperations = {
	INC = "const New = (Value + 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[New])",
	DEC = "const New = (Value - 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[New])",
	ASLM = "const New = bit32.lshift(Value, 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7C), bit32.rshift(Value, 7), ZeroNegative[New])",
	LSRM = "const New = bit32.rshift(Value, 1)\nPS = bit32.bor(bit32.band(PS, 0x7C), Value % 0x2, ZeroNegative[New])",
	ROLM = "const New = bit32.bor(bit32.lshift(Value, 1) % 0x100, bit32.band(PS, FlagCarry))\nPS = bit32.bor(bit32.band(PS, 0x7C), bit32.rshift(Value, 7), ZeroNegative[New])",
	RORM = "const New = bit32.bor(bit32.rshift(Value, 1), if bit32.btest(PS, FlagCarry) then 0x80 else 0)\nPS = bit32.bor(bit32.band(PS, 0x7C), Value % 0x2, ZeroNegative[New])",
}

-- Implied and accumulator operations (after the dummy read of the next byte)
const ImpliedOperations = {
	TAX = true, TAY = true, TSX = true, TXA = true, TXS = true, TYA = true,
	INX = true, INY = true, DEX = true, DEY = true,
	CLC = true, CLD = true, CLV = true, SEC = true, SED = true, CLI = true, SEI = true,
	NOP = true,
}

const AccumulatorOperations = {
	ASLA = "const Result = bit32.lshift(A, 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7C), bit32.rshift(A, 7), ZeroNegative[Result])\nA = Result",
	LSRA = "const Result = bit32.rshift(A, 1)\nPS = bit32.bor(bit32.band(PS, 0x7C), A % 0x2, ZeroNegative[Result])\nA = Result",
	ROLA = "const Result = bit32.bor(bit32.lshift(A, 1) % 0x100, bit32.band(PS, FlagCarry))\nPS = bit32.bor(bit32.band(PS, 0x7C), bit32.rshift(A, 7), ZeroNegative[Result])\nA = Result",
	RORA = "const Result = bit32.bor(bit32.rshift(A, 1), if bit32.btest(PS, FlagCarry) then 0x80 else 0)\nPS = bit32.bor(bit32.band(PS, 0x7C), A % 0x2, ZeroNegative[Result])\nA = Result",
}

const MemoryModes = { Zero = true, ZeroX = true, ZeroY = true, Abs = true, AbsX = true, AbsY = true, AbsXW = true, AbsYW = true, IndX = true, IndY = true, IndYW = true, Imm = true }

-- Body for a read instruction (Operation's text from ReadOperations, run with the local Value)
const function ReadBody(Mode: string, Operation: string): (number, boolean, string?)
	const Use = ReadOperations[Operation]
	-- Value read and committed: the common ending
	const function Done(PcAdvance: number): string
		return Commit(PcAdvance, "Value") .. "\n" .. Use .. "\nreturn"
	end
	-- Value defined as -1 when the address is not plain
	const function Guarded(Setup: string, Address: string, PcAdvance: number): string
		return `{Setup}\n{PlainRead(Address)}\nif Value >= 0 then\n{Shift(Done(PcAdvance), 1)}\nend`
	end

	if Mode == "Imm" then
		return 1, false, `const Value = {OperandByte}\n{Done(1)}`
	elseif Mode == "Zero" then
		return 2, false, `const Value = buffer.readu8(InternalRam, {OperandByte})\n{Done(1)}`
	elseif Mode == "ZeroX" or Mode == "ZeroY" then
		const Index = if Mode == "ZeroX" then "X" else "Y"
		return 3, false, `const Value = buffer.readu8(InternalRam, ({OperandByte} + {Index}) % 0x100)\n{Done(1)}`
	elseif Mode == "Abs" then
		return 3, true, Guarded(`const Address = {OperandWord}`, "Address", 2)
	elseif Mode == "AbsX" or Mode == "AbsY" then
		const Index = if Mode == "AbsX" then "X" else "Y"
		const Setup = `const Address = {OperandWord}\nconst Indexed = Address + {Index}`
		-- A page cross adds a dummy read from another address: left to the regular code
		return 3, true, `{Setup}\nif bit32.band(Indexed, 0xFF00) == bit32.band(Address, 0xFF00) then\n{Shift(Guarded("", "Indexed", 2), 1)}\nend`
	elseif Mode == "IndX" then
		return 5, false, `const ZeroPage = ({OperandByte} + X) % 0x100\nif ZeroPage < 0xFF then\n{Shift(Guarded("const Address = buffer.readu16(InternalRam, ZeroPage)", "Address", 1), 1)}\nend`
	elseif Mode == "IndY" then
		const Setup = "const Address = buffer.readu16(InternalRam, ZeroPage)\nconst Indexed = Address + Y"
		return 4, false, `const ZeroPage = {OperandByte}\nif ZeroPage < 0xFF then\n{Shift(Setup, 1)}\n\tif bit32.band(Indexed, 0xFF00) == bit32.band(Address, 0xFF00) then\n{Shift(Guarded("", "Indexed", 1), 2)}\n\tend\nend`
	end
	return 0, false, nil
end

-- Body for a store instruction: only to internal RAM (anything else may be a register)
const function WriteBody(Mode: string, Stored: string): (number, boolean, string?)
	-- Writes the byte at Target (an internal RAM address) and ends the instruction
	const function Store(Target: string, PcAdvance: number): string
		return `buffer.writeu8(InternalRam, {Target}, Stored)\n{LogWrite("Cycle")}\n{Commit(PcAdvance, "Stored")}\nreturn`
	end
	const Head = `const Stored = {Stored}\n`

	if Mode == "Zero" then
		return 2, false, `{Head}const Address = {OperandByte}\n{Store("Address", 1)}`
	elseif Mode == "ZeroX" or Mode == "ZeroY" then
		const Index = if Mode == "ZeroX" then "X" else "Y"
		return 3, false, `{Head}const Address = ({OperandByte} + {Index}) % 0x100\n{Store("Address", 1)}`
	elseif Mode == "Abs" then
		return 3, true, `{Head}const Address = {OperandWord}\nif Address < 0x2000 then\n{Shift(Store("bit32.band(Address, InternalRamMask)", 2), 1)}\nend`
	elseif Mode == "AbsXW" or Mode == "AbsYW" then
		const Index = if Mode == "AbsXW" then "X" else "Y"
		-- The dummy read (before the store) is from the base address' page, plain or not
		const Setup = `const Address = {OperandWord}\nconst Indexed = Address + {Index}\nconst Dummy = bit32.bor(bit32.band(Address, 0xFF00), Indexed % 0x100)\nconst Target = Indexed % 0x10000`
		return 4, true, `{Head}{Setup}\nif Target < 0x2000 and (Dummy < 0x2000 or PrgDirect[Dummy // 0x100] >= 0) then\n{Shift(Store("bit32.band(Target, InternalRamMask)", 2), 1)}\nend`
	elseif Mode == "IndX" then
		return 5, false, `{Head}const ZeroPage = ({OperandByte} + X) % 0x100\nif ZeroPage < 0xFF then\n\tconst Address = buffer.readu16(InternalRam, ZeroPage)\n\tif Address < 0x2000 then\n{Shift(Store("bit32.band(Address, InternalRamMask)", 1), 2)}\n\tend\nend`
	elseif Mode == "IndYW" then
		const Setup = "const Address = buffer.readu16(InternalRam, ZeroPage)\nconst Indexed = Address + Y\nconst Dummy = bit32.bor(bit32.band(Address, 0xFF00), Indexed % 0x100)\nconst Target = Indexed % 0x10000"
		return 5, false, `{Head}const ZeroPage = {OperandByte}\nif ZeroPage < 0xFF then\n{Shift(Setup, 1)}\n\tif Target < 0x2000 and (Dummy < 0x2000 or PrgDirect[Dummy // 0x100] >= 0) then\n{Shift(Store("bit32.band(Target, InternalRamMask)", 1), 2)}\n\tend\nend`
	end
	return 0, false, nil
end

-- Body for a read-modify-write instruction on internal RAM: read, write the old value, write the new one
const function ModifyBody(Mode: string, Operation: string): (number, boolean, string?)
	const Use = ModifyOperations[Operation]
	const function Done(Target: string, PcAdvance: number): string
		return `const Value = buffer.readu8(InternalRam, {Target})\n{Use}\nbuffer.writeu8(InternalRam, {Target}, New)\n{LogWrite("Cycle - 1")}\n{LogWrite("Cycle")}\n{Commit(PcAdvance, "New")}\nreturn`
	end

	if Mode == "Zero" then
		return 4, false, `const Address = {OperandByte}\n{Done("Address", 1)}`
	elseif Mode == "ZeroX" then
		return 5, false, `const Address = ({OperandByte} + X) % 0x100\n{Done("Address", 1)}`
	elseif Mode == "Abs" then
		return 5, true, `const Address = {OperandWord}\nif Address < 0x2000 then\n{Shift(Done("bit32.band(Address, InternalRamMask)", 2), 1)}\nend`
	elseif Mode == "AbsXW" then
		const Setup = "const Address = " .. OperandWord .. "\nconst Indexed = Address + X\nconst Dummy = bit32.bor(bit32.band(Address, 0xFF00), Indexed % 0x100)\nconst Target = Indexed % 0x10000"
		return 6, true, `{Setup}\nif Target < 0x2000 and (Dummy < 0x2000 or PrgDirect[Dummy // 0x100] >= 0) then\n{Shift(Done("bit32.band(Target, InternalRamMask)", 2), 1)}\nend`
	end
	return 0, false, nil
end

const BranchConditions = {
	BCC = "not bit32.btest(PS, FlagCarry)",
	BCS = "bit32.btest(PS, FlagCarry)",
	BEQ = "bit32.btest(PS, FlagZero)",
	BMI = "bit32.btest(PS, FlagNegative)",
	BNE = "not bit32.btest(PS, FlagZero)",
	BPL = "not bit32.btest(PS, FlagNegative)",
	BVC = "not bit32.btest(PS, FlagOverflow)",
	BVS = "bit32.btest(PS, FlagOverflow)",
}

-- Returns the fast path code for an opcode (statements for the start of its handler), or nil
function Fast.Generate(Operation: string, Mode: string): string?
	if ReadOperations[Operation] ~= nil and MemoryModes[Mode] then
		-- Immediate NOPs read their operand; the other NOPs read memory like loads
		const N, TwoByte, Body = ReadBody(Mode, Operation)
		return if Body then Wrap(N, TwoByte, Body) else nil
	end

	if WriteValues[Operation] ~= nil and MemoryModes[Mode] then
		const N, TwoByte, Body = WriteBody(Mode, WriteValues[Operation])
		return if Body then Wrap(N, TwoByte, Body) else nil
	end

	if ModifyOperations[Operation] ~= nil then
		const N, TwoByte, Body = ModifyBody(Mode, Operation)
		return if Body then Wrap(N, TwoByte, Body) else nil
	end

	if (Mode == "Imp" or Mode == "Acc") and (ImpliedOperations[Operation] or AccumulatorOperations[Operation]) then
		return nil -- see Fast.GenerateImplied
	end

	const Condition = BranchConditions[Operation]
	if Condition ~= nil then
		-- Not taken: one cycle. Taken without a page cross: the operand and a dummy read of the next byte
		return `const Cycle = CycleCount + 2\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0 and Pc % 0x100 < 0xFF then\n		const Operand = {OperandByte}\n		if {Condition} then\n			const Offset = if Operand >= 0x80 then Operand - 0x100 else Operand\n			const Next = Pc + 1\n			const Target = Next + Offset\n			if bit32.band(Target, 0xFF00) == bit32.band(Next, 0xFF00) then\n				const Dummy = buffer.readu8(CartMemory, Base + Pc % 0x100 + 1)\n				PC = Target\n				CycleCount = Cycle\n				ExternalOpenBus = Dummy\n				InternalOpenBus = Dummy\n				if Offset < 0 then\n					TrySkipLoop(Next - 2, Target, false)\n				end\n				return\n			end\n		else\n			PC = Pc + 1\n			CycleCount = Cycle - 1\n			ExternalOpenBus = Operand\n			InternalOpenBus = Operand\n			return\n		end\n	end\nend`
	end

	if Operation == "JMPA" then
		return `const Cycle = CycleCount + 2\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0 and Pc % 0x100 < 0xFF then\n		const Operand = {OperandWord}\n		const High = Operand // 0x100\n		CycleCount = Cycle\n		ExternalOpenBus = High\n		InternalOpenBus = High\n		PC = Operand\n		if Operand == Pc - 1 then\n			TrySkipJumpLoop(Operand)\n		end\n		return\n	end\nend`
	end

	if Operation == "JSR" then
		-- Operand low byte, dummy stack read, push of the return address (the high byte first), operand high byte
		return `const Cycle = CycleCount + 5\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0 and Pc % 0x100 < 0xFF then\n		const Target = {OperandWord}\n		const Return = (Pc + 1) % 0x10000\n		const Stack = SP\n		buffer.writeu8(InternalRam, 0x100 + Stack, bit32.rshift(Return, 8))\n		buffer.writeu8(InternalRam, 0x100 + (Stack - 1) % 0x100, Return % 0x100)\n		SP = (Stack - 2) % 0x100\n		if LogWriteCycles then\n			WriteLogCount += 2\n			WriteLog[(WriteLogCount - 1) % WriteLogSize + 1] = Cycle - 2\n			WriteLog[WriteLogCount % WriteLogSize + 1] = Cycle - 1\n		end\n		PC = Target\n		CycleCount = Cycle\n		ExternalOpenBus = Target // 0x100\n		InternalOpenBus = Target // 0x100\n		return\n	end\nend`
	end

	if Operation == "RTS" then
		-- Dummy read of the next byte, dummy stack read, pop of the address, read of the byte it points to
		return `const Cycle = CycleCount + 5\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0 then\n		const Stack = SP\n		const Address = buffer.readu8(InternalRam, 0x100 + (Stack + 1) % 0x100) + buffer.readu8(InternalRam, 0x100 + (Stack + 2) % 0x100) * 0x100\n		const TargetBase = PrgDirect[Address // 0x100]\n		if TargetBase >= 0 then\n			const Value = buffer.readu8(CartMemory, TargetBase + Address % 0x100)\n			SP = (Stack + 2) % 0x100\n			PC = (Address + 1) % 0x10000\n			CycleCount = Cycle\n			ExternalOpenBus = Value\n			InternalOpenBus = Value\n			return\n		end\n	end\nend`
	end

	if Operation == "PHA" or Operation == "PHP" then
		const Pushed = if Operation == "PHA" then "A" else "bit32.bor(PS, FlagBreak, FlagReserved)"
		return `const Cycle = CycleCount + 2\nif Cycle < SlowCycle and PrgDirect[PC // 0x100] >= 0 then\n	const Pushed = {Pushed}\n	const Stack = SP\n	buffer.writeu8(InternalRam, 0x100 + Stack, Pushed)\n	SP = (Stack - 1) % 0x100\n{Shift(LogWrite("Cycle"), 1)}\n	CycleCount = Cycle\n	ExternalOpenBus = Pushed\n	InternalOpenBus = Pushed\n	return\nend`
	end

	if Operation == "PLA" or Operation == "PLP" then
		const After = if Operation == "PLA"
			then "A = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])"
			else "PS = bit32.band(Value, 0xCF)\nif IrqFlag ~= 0 then\n\tWakeInterrupts()\nend"
		return `const Cycle = CycleCount + 3\nif Cycle < SlowCycle and PrgDirect[PC // 0x100] >= 0 then\n	const Stack = (SP + 1) % 0x100\n	const Value = buffer.readu8(InternalRam, 0x100 + Stack)\n	SP = Stack\n	CycleCount = Cycle\n	ExternalOpenBus = Value\n	InternalOpenBus = Value\n{Shift(After, 1)}\n	return\nend`
	end

	return nil
end

-- Implied and accumulator instructions: the dummy read of the next byte, then the operation (Text)
function Fast.GenerateImplied(Operation: string, Text: string): string?
	if not (ImpliedOperations[Operation] or AccumulatorOperations[Operation]) then
		return nil
	end
	const Body = if AccumulatorOperations[Operation] then AccumulatorOperations[Operation] else Text
	return `const Cycle = CycleCount + 1\nif Cycle < SlowCycle then\n	const Pc = PC\n	const Base = PrgDirect[Pc // 0x100]\n	if Base >= 0 then\n		const Dummy = {OperandByte}\n		CycleCount = Cycle\n		ExternalOpenBus = Dummy\n		InternalOpenBus = Dummy\n{Shift(Body, 2)}\n		return\n	end\nend`
end

-- The fast path text for RunFrame's dispatch loop, where the registers and clocks are locals (a, x, y, ps, sp,
-- pc, cycles, slow and the open bus latches busE, busI): the same statements with those names, `continue` for
-- `return`, and the few calls that use the upvalue state wrapped to write it back and read it again
const LocalNames = {
	A = "a", X = "x", Y = "y", PS = "ps", SP = "sp", PC = "pc",
	CycleCount = "cycles", SlowCycle = "slow",
	ExternalOpenBus = "busE", InternalOpenBus = "busI",
}

function Fast.Inline(Text: string): string
	-- The opcode was fetched from the page in Page, and the operand is on the same page unless it starts a new one
	Text = string.gsub(Text, "const Base = PrgDirect%[Pc // 0x100%]\n(\t*)if Base >= 0", "const Base = Page\n%1if Pc %% 0x100 ~= 0")
	-- PrgDirect holds -1 for a page that is not directly readable
	Text = string.gsub(Text, "(%w*[Bb]ase) >= 0", "%1 ~= -1")
	Text = string.gsub(Text, "Value >= 0", "Value ~= -1")
	-- A path that reads no operand through Base has no use for it
	const _, Uses = string.gsub(Text, "%f[%w_]Base%f[^%w_]", "")
	if Uses == 1 then
		Text = string.gsub(Text, "\t*const Base = Page\n", "")
	end
	local Result = string.gsub(Text, "[%a_][%w_]*", function(Name: string): string?
		return LocalNames[Name]
	end)
	-- A bare `return` ends the instruction: next one
	Result = string.gsub(Result, "(\t*)return\n", "%1op = -1\n%1break\n")
	Result = string.gsub(Result, "(\t*)return$", "%1op = -1\n%1break")
	-- WakeInterrupts clears SlowCycle
	Result = string.gsub(Result, "(\t*)WakeInterrupts%(%)", "%1WakeInterrupts()\n%1slow = 0")
	-- The idle loop skippers move CycleCount
	Result = string.gsub(Result, "(\t*)(TrySkip%w+%b())", "%1CycleCount = cycles\n%1%2\n%1cycles = CycleCount\n%1pend = PrevRunIrq or PrevNeedNmi")
	return Result
end

return Fast
