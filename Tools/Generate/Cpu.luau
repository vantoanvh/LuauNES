--!optimize 2

--[[
	Generates Source/Core/Generated/Cpu.luau: inserts one handler per opcode into Tools/Generate/Cpu.luau.template.
	Each handler is the operand fetch for its addressing mode followed by its operation, matching MesenCE's
	NesCpu opcode and addressing mode tables (FetchOperand + the operation function).

	RunFrame's instruction loop is generated too: it keeps the registers and clocks in locals and runs the common
	instructions inline (the fast paths from CpuFastPaths.luau, which are also the first thing each opcode handler
	tries); any other instruction goes through its regular handler.

	Usage: lute run Tools/Generate/Cpu.luau
]]

const Fs = require("@lute/fs")
const FastPaths = require("./CpuFastPaths")

const TemplatePath = "Tools/Generate/Cpu.luau.template"
const OutputPath = "Source/Core/Generated/Cpu.luau"
const Marker = "\t--@OPCODES@"

-- MesenCE's NesCpu opTable, row by row (16 opcodes per row)
const OperationTable = [[
BRK ORA HLT SLO NOP ORA ASLM SLO PHP ORA ASLA AAC NOP ORA ASLM SLO
BPL ORA HLT SLO NOP ORA ASLM SLO CLC ORA NOP SLO NOP ORA ASLM SLO
JSR AND HLT RLA BIT AND ROLM RLA PLP AND ROLA AAC BIT AND ROLM RLA
BMI AND HLT RLA NOP AND ROLM RLA SEC AND NOP RLA NOP AND ROLM RLA
RTI EOR HLT SRE NOP EOR LSRM SRE PHA EOR LSRA ASR JMPA EOR LSRM SRE
BVC EOR HLT SRE NOP EOR LSRM SRE CLI EOR NOP SRE NOP EOR LSRM SRE
RTS ADC HLT RRA NOP ADC RORM RRA PLA ADC RORA ARR JMPI ADC RORM RRA
BVS ADC HLT RRA NOP ADC RORM RRA SEI ADC NOP RRA NOP ADC RORM RRA
NOP STA NOP SAX STY STA STX SAX DEY NOP TXA ANE STY STA STX SAX
BCC STA HLT SHAZ STY STA STX SAX TYA STA TXS TAS SHY STA SHX SHAA
LDY LDA LDX LAX LDY LDA LDX LAX TAY LDA TAX ATX LDY LDA LDX LAX
BCS LDA HLT LAX LDY LDA LDX LAX CLV LDA TSX LAS LDY LDA LDX LAX
CPY CPA NOP DCP CPY CPA DEC DCP INY CPA DEX AXS CPY CPA DEC DCP
BNE CPA HLT DCP NOP CPA DEC DCP CLD CPA NOP DCP NOP CPA DEC DCP
CPX SBC NOP ISB CPX SBC INC ISB INX SBC NOP SBC CPX SBC INC ISB
BEQ SBC HLT ISB NOP SBC INC ISB SED SBC NOP ISB NOP SBC INC ISB
]]

-- MesenCE's NesCpu addrMode table
const ModeTable = [[
Imp IndX None IndX Zero Zero Zero Zero Imp Imm Acc Imm Abs Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
Other IndX None IndX Zero Zero Zero Zero Imp Imm Acc Imm Abs Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
Imp IndX None IndX Zero Zero Zero Zero Imp Imm Acc Imm Abs Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
Imp IndX None IndX Zero Zero Zero Zero Imp Imm Acc Imm Ind Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
Imm IndX Imm IndX Zero Zero Zero Zero Imp Imm Imp Imm Abs Abs Abs Abs
Rel IndYW None Other ZeroX ZeroX ZeroY ZeroY Imp AbsYW Imp Other Other AbsXW Other Other
Imm IndX Imm IndX Zero Zero Zero Zero Imp Imm Imp Imm Abs Abs Abs Abs
Rel IndY None IndY ZeroX ZeroX ZeroY ZeroY Imp AbsY Imp AbsY AbsX AbsX AbsY AbsY
Imm IndX Imm IndX Zero Zero Zero Zero Imp Imm Imp Imm Abs Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
Imm IndX Imm IndX Zero Zero Zero Zero Imp Imm Imp Imm Abs Abs Abs Abs
Rel IndY None IndYW ZeroX ZeroX ZeroX ZeroX Imp AbsY Imp AbsYW AbsX AbsX AbsXW AbsXW
]]

-- Modes at or above Zero read memory for GetOperandValue (MesenCE's NesAddrMode order)
const MemoryModes = {
	Zero = true,
	Abs = true,
	ZeroX = true,
	ZeroY = true,
	Ind = true,
	IndX = true,
	IndY = true,
	IndYW = true,
	AbsX = true,
	AbsXW = true,
	AbsY = true,
	AbsYW = true,
	Other = true,
}

-- Operand fetch per addressing mode (MesenCE's FetchOperand); defines the local Operand.
-- Indexed modes: @BASE@ is the base address expression, @INDEX@ the index register; read-only
-- instructions only do the dummy read on a page cross, writes always do it.
const IndexedReadOnly = [[
		const Base = @BASE@
		const Indexed = Base + @INDEX@
		if bit32.band(Indexed, 0xFF00) ~= bit32.band(Base, 0xFF00) then
			MemoryRead((Indexed - 0x100) % 0x10000)
		end
		const Operand = Indexed % 0x10000
]]

const IndexedWrite = [[
		const Base = @BASE@
		const Indexed = Base + @INDEX@
		MemoryRead((Indexed - (if bit32.band(Indexed, 0xFF00) ~= bit32.band(Base, 0xFF00) then 0x100 else 0)) % 0x10000)
		const Operand = Indexed % 0x10000
]]

const function Indexed(Template: string, Base: string, Index: string): string
	return (string.gsub(string.gsub(Template, "@BASE@", Base), "@INDEX@", Index))
end

const Fetches = {
	None = "\t\tconst Operand = 0\n",
	Acc = "\t\tPeekByte()\n\t\tconst Operand = 0\n",
	Imp = "\t\tPeekByte()\n\t\tconst Operand = 0\n",
	Imm = "\t\tconst Operand = ReadByte()\n",
	Rel = "\t\tconst Operand = ReadByte()\n",
	Zero = "\t\tconst Operand = ReadByte()\n",
	ZeroX = "\t\tconst ZeroPage = ReadByte()\n\t\tReadLowRam(ZeroPage)\n\t\tconst Operand = (ZeroPage + X) % 0x100\n",
	ZeroY = "\t\tconst ZeroPage = ReadByte()\n\t\tReadLowRam(ZeroPage)\n\t\tconst Operand = (ZeroPage + Y) % 0x100\n",
	Ind = "\t\tconst Operand = ReadWord()\n",
	IndX = "\t\tconst ZeroPage = ReadByte()\n\t\tReadLowRam(ZeroPage)\n\t\tconst Operand = ReadZeroPageWord((ZeroPage + X) % 0x100)\n",
	IndY = Indexed(IndexedReadOnly, "ReadZeroPageWord(ReadByte())", "Y"),
	IndYW = Indexed(IndexedWrite, "ReadZeroPageWord(ReadByte())", "Y"),
	Abs = "\t\tconst Operand = ReadWord()\n",
	AbsX = Indexed(IndexedReadOnly, "ReadWord()", "X"),
	AbsXW = Indexed(IndexedWrite, "ReadWord()", "X"),
	AbsY = Indexed(IndexedReadOnly, "ReadWord()", "Y"),
	AbsYW = Indexed(IndexedWrite, "ReadWord()", "Y"),
	Other = "",
}

-- Operation bodies; @VALUE@ is GetOperandValue for the opcode's mode
const Operations = {
	AND = "A = bit32.band(A, @VALUE@)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	EOR = "A = bit32.bxor(A, @VALUE@)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	ORA = "A = bit32.bor(A, @VALUE@)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	ADC = "Add(@VALUE@)",
	SBC = "Add(bit32.bxor(@VALUE@, 0xFF))",
	CPA = "Compare(A, @VALUE@)",
	CPX = "Compare(X, @VALUE@)",
	CPY = "Compare(Y, @VALUE@)",
	INC = [[
local Value = MemoryRead(Operand)
PS = bit32.band(PS, 0x7D)
MemoryWrite(Operand, Value)
Value = (Value + 1) % 0x100
PS = bit32.bor(PS, ZeroNegative[Value])
MemoryWrite(Operand, Value)]],
	DEC = [[
local Value = MemoryRead(Operand)
PS = bit32.band(PS, 0x7D)
MemoryWrite(Operand, Value)
Value = (Value - 1) % 0x100
PS = bit32.bor(PS, ZeroNegative[Value])
MemoryWrite(Operand, Value)]],
	ASLM = "const Value = MemoryRead(Operand)\nMemoryWrite(Operand, Value)\nMemoryWrite(Operand, ShiftLeft(Value))",
	LSRM = "const Value = MemoryRead(Operand)\nMemoryWrite(Operand, Value)\nMemoryWrite(Operand, ShiftRight(Value))",
	ROLM = "const Value = MemoryRead(Operand)\nMemoryWrite(Operand, Value)\nMemoryWrite(Operand, RotateLeft(Value))",
	RORM = "const Value = MemoryRead(Operand)\nMemoryWrite(Operand, Value)\nMemoryWrite(Operand, RotateRight(Value))",
	ASLA = "A = ShiftLeft(A)",
	LSRA = "A = ShiftRight(A)",
	ROLA = "A = RotateLeft(A)",
	RORA = "A = RotateRight(A)",
	JMPA = [[
if Operand == PC - 3 then
	PC = Operand
	TrySkipJumpLoop(Operand)
else
	PC = Operand
end]],
	JMPI = [[
if Operand % 0x100 == 0xFF then
	const Low = MemoryRead(Operand)
	PC = bit32.bor(bit32.lshift(MemoryRead(Operand - 0xFF), 8), Low)
else
	const Low = MemoryRead(Operand)
	PC = bit32.bor(bit32.lshift(MemoryRead(Operand + 1), 8), Low)
end]],
	BCC = "Branch(not bit32.btest(PS, FlagCarry), Operand)",
	BCS = "Branch(bit32.btest(PS, FlagCarry), Operand)",
	BEQ = "Branch(bit32.btest(PS, FlagZero), Operand)",
	BMI = "Branch(bit32.btest(PS, FlagNegative), Operand)",
	BNE = "Branch(not bit32.btest(PS, FlagZero), Operand)",
	BPL = "Branch(not bit32.btest(PS, FlagNegative), Operand)",
	BVC = "Branch(not bit32.btest(PS, FlagOverflow), Operand)",
	BVS = "Branch(bit32.btest(PS, FlagOverflow), Operand)",
	BIT = [[
const Value = @VALUE@
local Flags = bit32.bor(bit32.band(PS, 0x3D), bit32.band(Value, 0xC0))
if bit32.band(A, Value) == 0 then
	Flags = bit32.bor(Flags, FlagZero)
end
PS = Flags]],
	LDA = "A = @VALUE@\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	LDX = "X = @VALUE@\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[X])",
	LDY = "Y = @VALUE@\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Y])",
	STA = "MemoryWrite(Operand, A)",
	STX = "MemoryWrite(Operand, X)",
	STY = "MemoryWrite(Operand, Y)",
	TAX = "X = A\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[X])",
	TAY = "Y = A\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Y])",
	TSX = "X = SP\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[X])",
	TXA = "A = X\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	TXS = "SP = X",
	TYA = "A = Y\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	PHA = "Push(A)",
	PHP = "Push(bit32.bor(PS, FlagBreak, FlagReserved))",
	PLA = "ReadLowRam(0x100 + SP)\nA = Pop()\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	PLP = "ReadLowRam(0x100 + SP)\nPS = bit32.band(Pop(), 0xCF)\nif IrqFlag ~= 0 then\n\tWakeInterrupts()\nend",
	INX = "X = (X + 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[X])",
	INY = "Y = (Y + 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Y])",
	DEX = "X = (X - 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[X])",
	DEY = "Y = (Y - 1) % 0x100\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Y])",
	JSR = [[
const Low = ReadByte()
ReadLowRam(0x100 + SP)
PushWord(PC)
PC = bit32.bor(bit32.lshift(ReadByte(), 8), Low)]],
	RTS = [[
ReadLowRam(0x100 + SP)
const Address = PopWord()
PC = Address
PeekByte()
PC = (Address + 1) % 0x10000]],
	CLC = "PS = bit32.band(PS, 0xFE)",
	CLD = "PS = bit32.band(PS, 0xF7)",
	CLI = "PS = bit32.band(PS, 0xFB)\nif IrqFlag ~= 0 then\n\tWakeInterrupts()\nend",
	CLV = "PS = bit32.band(PS, 0xBF)",
	SEC = "PS = bit32.bor(PS, FlagCarry)",
	SED = "PS = bit32.bor(PS, 0x08)",
	SEI = "PS = bit32.bor(PS, FlagInterrupt)\nif IrqFlag ~= 0 then\n\tWakeInterrupts()\nend",
	BRK = [[
PushWord((PC + 1) % 0x10000)
const Flags = bit32.bor(PS, FlagBreak, FlagReserved)
local Vector = IrqVector
if NeedNmi then
	NeedNmi = false
	WakeInterrupts()
	Vector = NmiVector
end
Push(Flags)
PS = bit32.bor(PS, FlagInterrupt)
WakeInterrupts()
PC = ReadVector(Vector)
-- The first instruction of the handler runs before an NMI can start
PrevNeedNmi = false
WakeInterrupts()]],
	RTI = "ReadLowRam(0x100 + SP)\nPS = bit32.band(Pop(), 0xCF)\nif IrqFlag ~= 0 then\n\tWakeInterrupts()\nend\nPC = PopWord()",
	NOP = "@VALUE@",
	SLO = [[
const Value = @VALUE@
MemoryWrite(Operand, Value)
const Shifted = ShiftLeft(Value)
A = bit32.bor(A, Shifted)
PS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])
MemoryWrite(Operand, Shifted)]],
	SRE = [[
const Value = @VALUE@
MemoryWrite(Operand, Value)
const Shifted = ShiftRight(Value)
A = bit32.bxor(A, Shifted)
PS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])
MemoryWrite(Operand, Shifted)]],
	RLA = [[
const Value = @VALUE@
MemoryWrite(Operand, Value)
const Shifted = RotateLeft(Value)
A = bit32.band(A, Shifted)
PS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])
MemoryWrite(Operand, Shifted)]],
	RRA = [[
const Value = @VALUE@
MemoryWrite(Operand, Value)
const Shifted = RotateRight(Value)
Add(Shifted)
MemoryWrite(Operand, Shifted)]],
	SAX = "MemoryWrite(Operand, bit32.band(A, X))",
	LAX = "const Value = @VALUE@\nX = Value\nA = Value\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[Value])",
	DCP = [[
local Value = @VALUE@
MemoryWrite(Operand, Value)
Value = (Value - 1) % 0x100
Compare(A, Value)
MemoryWrite(Operand, Value)]],
	ISB = [[
local Value = @VALUE@
MemoryWrite(Operand, Value)
Value = (Value + 1) % 0x100
Add(bit32.bxor(Value, 0xFF))
MemoryWrite(Operand, Value)]],
	AAC = [[
A = bit32.band(A, @VALUE@)
PS = bit32.bor(bit32.band(PS, 0x7C), ZeroNegative[A], bit32.rshift(A, 7))]],
	ASR = [[
A = bit32.band(A, @VALUE@)
PS = bit32.bor(bit32.band(PS, 0x7C), A % 0x2)
A = bit32.rshift(A, 1)
PS = bit32.bor(PS, ZeroNegative[A])]],
	ARR = [[
A = bit32.bor(bit32.rshift(bit32.band(A, @VALUE@), 1), if bit32.btest(PS, FlagCarry) then 0x80 else 0)
local Flags = bit32.bor(bit32.band(PS, 0x3C), ZeroNegative[A])
if bit32.btest(A, 0x40) then
	Flags = bit32.bor(Flags, FlagCarry)
end
if bit32.bxor(bit32.band(Flags, FlagCarry), bit32.rshift(A, 5) % 0x2) ~= 0 then
	Flags = bit32.bor(Flags, FlagOverflow)
end
PS = Flags]],
	ATX = "A = @VALUE@\nX = A\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	AXS = [[
const OperandValue = @VALUE@
const Masked = bit32.band(A, X)
X = (Masked - OperandValue) % 0x100
PS = bit32.bor(bit32.band(PS, 0x7C), if Masked >= OperandValue then FlagCarry else 0, ZeroNegative[X])]],
	SHY = "StoreHighAnd(ReadWord(), X, Y)",
	SHX = "StoreHighAnd(ReadWord(), Y, X)",
	SHAA = "StoreHighAnd(ReadWord(), Y, bit32.band(X, A))",
	SHAZ = "StoreHighAnd(ReadZeroPageWord(ReadByte()), Y, bit32.band(X, A))",
	TAS = "StoreHighAnd(ReadWord(), Y, bit32.band(X, A))\nSP = bit32.band(X, A)",
	HLT = [[
-- The CPU freezes: re-execute this opcode forever with interrupts blocked
PC = (PC - 1) % 0x10000
PrevRunIrq = false
PrevNeedNmi = false
WakeInterrupts()
if OnCrash then
	OnCrash()
end]],
	ANE = "A = bit32.band(bit32.bor(A, 0xEE), X, @VALUE@)\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
	LAS = "A = bit32.band(@VALUE@, SP)\nX = A\nSP = A\nPS = bit32.bor(bit32.band(PS, 0x7D), ZeroNegative[A])",
}

const function Words(Text: string): { string }
	const Result: { string } = {}
	for Word in string.gmatch(Text, "%S+") do
		table.insert(Result, Word)
	end
	return Result
end

const function Indent(Code: string): string
	return (string.gsub(Code, "[^\n]+", "\t\t%0"))
end

const OperationNames = Words(OperationTable)
const ModeNames = Words(ModeTable)
assert(#OperationNames == 256 and #ModeNames == 256, "opcode tables must have 256 entries")

const Handlers = { "\tconst Opcodes: { [string]: () -> () } = {}\n" }
const InlineItems: { { Opcode: number, Code: string } } = {}
const DispatchEntries: { string } = {}
for Opcode = 0, 255 do
	const Operation = OperationNames[Opcode + 1]
	const Mode = ModeNames[Opcode + 1]
	const Body = Operations[Operation] or error(`no operation template for {Operation}`)
	const Read = if Mode == "Zero" or Mode == "ZeroX" or Mode == "ZeroY" then "ReadLowRam(Operand)" else "MemoryRead(Operand)"
	const Value = if MemoryModes[Mode] then Read else "Operand"
	local Fetch = Fetches[Mode] or error(`no fetch template for {Mode}`)

	-- A NOP with a non-memory operand reads nothing more: drop the bare value expression
	local Code = string.gsub(Body, "@VALUE@", Value)
	if Code == "Operand" then
		Code = ""
	end

	-- When the operation ignores Operand, keep only the fetch's bus reads
	if not string.find(Code, "Operand", 1, true) then
		Fetch = string.gsub(Fetch, "\t\tconst Operand = ([^\n]+)\n", function(Expression: string): string
			return if string.match(Expression, "^Read") then `\t\t{Expression}\n` else ""
		end)
	end

	const Lines = if Code == "" then "" else `{Indent(Code)}\n`
	const Hex = string.format("%02X", Opcode)

	-- All the instruction's cycles at once when they are plain and no slow cycle is due (CpuFastPaths.luau)
	local FastCode = FastPaths.Generate(Operation, Mode)
	if FastCode == nil and (Mode == "Imp" or Mode == "Acc") then
		FastCode = FastPaths.GenerateImplied(Operation, Code)
	end
	if FastCode ~= nil then
		table.insert(InlineItems, { Opcode = Opcode, Code = FastPaths.Inline(FastCode) })
	end

	table.insert(Handlers, `\t-- {Operation} {Mode}\n\tfunction Opcodes.Op{Hex}()\n{Fetch}{Lines}\tend\n`)
	table.insert(DispatchEntries, `\t\t[0x{Hex}] = Opcodes.Op{Hex},\n`)
end

table.insert(Handlers, `\tconst Dispatch = \{\n{table.concat(DispatchEntries)}\t}\n`)

-- How often each opcode runs (in games and test ROMs, relative): the loop drops the ones that matter least
-- when the module would be too long for a Roblox script. An opcode that is not listed weighs 1.
const OpcodeWeights: { [number]: number } = {
	[0x05] = 3, [0x08] = 4, [0x09] = 7, [0x0A] = 4, [0x10] = 52, [0x18] = 218, [0x20] = 84, [0x24] = 2, [0x28] = 4, [0x29] = 21, [0x2C] = 46, [0x2D] = 247, [0x30] = 4, [0x36] = 3, [0x38] = 13, [0x40] = 1, [0x45] = 19, [0x46] = 1, [0x48] = 32, [0x49] = 37, [0x4A] = 62, [0x4C] = 131, [0x59] = 1, [0x5D] = 52, [0x60] = 83, [0x65] = 122, [0x66] = 48, [0x68] = 17, [0x69] = 77, [0x6A] = 17, [0x6C] = 1, [0x6D] = 2, [0x7D] = 18, [0x84] = 4, [0x85] = 254, [0x86] = 27, [0x88] = 400, [0x8A] = 9, [0x8C] = 2, [0x8D] = 60, [0x90] = 56, [0x91] = 5, [0x95] = 5, [0x98] = 67, [0x99] = 79, [0x9A] = 6, [0x9D] = 57, [0xA0] = 11, [0xA2] = 6, [0xA4] = 9, [0xA5] = 248, [0xA6] = 33, [0xA8] = 62, [0xA9] = 95, [0xAA] = 25, [0xAD] = 29, [0xB0] = 343, [0xB1] = 13, [0xB5] = 4, [0xB9] = 13, [0xBA] = 3, [0xBC] = 4, [0xBD] = 90, [0xC0] = 1, [0xC4] = 1, [0xC5] = 21, [0xC6] = 3, [0xC8] = 44, [0xC9] = 400, [0xCA] = 140, [0xD0] = 400, [0xD5] = 1, [0xD8] = 3, [0xDD] = 6, [0xDE] = 6, [0xE0] = 11, [0xE4] = 5, [0xE6] = 327, [0xE8] = 37, [0xE9] = 297, [0xEA] = 60, [0xF0] = 64, [0xF1] = 1, [0xF9] = 1, [0xFE] = 5,
}

-- Roblox scripts hold fewer than 200000 characters (Tools/MakeModel.luau refuses a longer one)
const MaxModuleLength = 199000

-- RunFrame's dispatch loop: a balanced tree over the opcodes that have a fast path, each leaf running the
-- instruction with the registers in locals; an instruction that is not plain falls out of the tree to its
-- regular handler (see CpuFastPaths.luau)
const function Block(Code: string, Tabs: number): string
	return (string.gsub(Code, "[^\n]+", string.rep("\t", Tabs) .. "%0"))
end

-- A leaf's guards nest: `if Cycle < slow then ... if Base ~= -1 then ... end end`. When the if is the last
-- statement, failing it ends the leaf just as well as `break` (out of the repeat, to the regular handler), so the
-- guard can be an early exit and its body needs no further indentation: much shorter and easier to read.
const function Flatten(Code: string): string
	const Lines = {}
	for _, Line in string.split(Code, "\n") do
		if Line ~= "" then
			table.insert(Lines, Line)
		end
	end

	while true do
		local Last = #Lines
		if Last < 3 or Lines[Last] ~= "end" then
			break
		end

		-- The line that opens the last statement: the nearest earlier line without indentation
		local Open = Last - 1
		while Open >= 1 and string.sub(Lines[Open], 1, 1) == "\t" do
			Open -= 1
		end
		const Condition = if Open >= 1 then string.match(Lines[Open], "^if (.+) then$") else nil
		if Condition == nil or Open == Last - 1 then
			break
		end
		local HasElse = false
		for Index = Open + 1, Last - 1 do
			if string.match(Lines[Index], "^else") then
				HasElse = true
			end
		end
		if HasElse then
			break
		end

		const Flattened = {}
		for Index = 1, Open - 1 do
			table.insert(Flattened, Lines[Index])
		end
		table.insert(Flattened, `if not ({Condition}) then break end`)
		for Index = Open + 1, Last - 1 do
			table.insert(Flattened, (string.gsub(Lines[Index], "^\t", "")))
		end
		table.move(Flattened, 1, #Flattened, 1, Lines)
		for Index = #Flattened + 1, #Lines do
			Lines[Index] = nil
		end
	end

	return table.concat(Lines, "\n")
end

-- Opcodes per comparison chain at the bottom of the tree
const ChainLength = 4

const function Tree(Items: { { Opcode: number, Code: string } }, First: number, Last: number): string
	if Last - First + 1 <= ChainLength then
		local Text = ""
		for Index = First, Last do
			Text ..= `{if Index == First then "if" else "elseif"} op == {Items[Index].Opcode} then\n{Block(Flatten(Items[Index].Code), 1)}\n`
		end
		return Text .. "end"
	end

	const Middle = (First + Last) // 2
	return `if op <= {Items[Middle].Opcode} then\n{Block(Tree(Items, First, Middle), 1)}\nelse\n{Block(Tree(Items, Middle + 1, Last), 1)}\nend`
end

const Spill = "A = a\nX = x\nY = y\nPS = ps\nSP = sp\nPC = pc\nCycleCount = cycles\nExternalOpenBus = busE\nInternalOpenBus = busI"

const RunLoopHead = [=[
-- Registers and clocks live in locals while instructions run on the fast paths. They are written back before
-- anything else reads them (the regular handlers, slow reads, interrupts) and read again after.
const PrgDirect = PrgDirect
const CartMemory = CartMemory
const InternalRam = InternalRam
const InternalRamMask = InternalRamMask
const ZeroNegative = ZeroNegative
const LogWriteCycles = LogWriteCycles
local a, x, y, ps, sp, pc = A, X, Y, PS, SP, PC
local cycles, slow = CycleCount, SlowCycle
local busE, busI = ExternalOpenBus, InternalOpenBus
local pend = PrevRunIrq or PrevNeedNmi

while true do
	local op = 0
	const Fetch = cycles + 1
	const Page = PrgDirect[pc // 0x100]

	if Fetch < slow and Page ~= -1 then
		op = buffer.readu8(CartMemory, Page + pc % 0x100)
		pc = (pc + 1) % 0x10000
		cycles = Fetch
		busE = op
		busI = op
]=]

const RunLoopAfterTree = [=[

		if op < 0 then
			-- A plain instruction ran: the interrupt poll the regular path makes after every instruction
			if pend then
]=]

const RunLoopMiddle = [=[
				Interrupt()
				if FrameStopped then
					break
				end
				a, x, y, ps, sp, pc = A, X, Y, PS, SP, PC
				cycles, slow = CycleCount, SlowCycle
				busE, busI = ExternalOpenBus, InternalOpenBus
				pend = PrevRunIrq or PrevNeedNmi
			end
			continue
		end

		-- Not a plain instruction: the regular handler runs it
]=]

const RunLoopElse = [=[
	else
]=]

const RunLoopTail = [=[
		op = SlowRead(pc, true)
		PC = (pc + 1) % 0x10000
	end

	Dispatch[op]()

	if PrevRunIrq or PrevNeedNmi then
		Interrupt()
	end

	if FrameStopped then
		break
	end

	a, x, y, ps, sp, pc = A, X, Y, PS, SP, PC
	cycles, slow = CycleCount, SlowCycle
	busE, busI = ExternalOpenBus, InternalOpenBus
	pend = PrevRunIrq or PrevNeedNmi
end]=]

const function BuildLoop(Items: { { Opcode: number, Code: string } }): string
	const Text = RunLoopHead .. "\t\trepeat\n" .. Block(Tree(Items, 1, #Items), 3) .. "\n\t\tuntil true\n" .. RunLoopAfterTree .. Block(Spill, 4) .. "\n" .. RunLoopMiddle .. Block(Spill, 2) .. "\n" .. RunLoopElse .. Block(Spill, 2) .. "\n" .. RunLoopTail
	return Block(Text, 2)
end

const TemplateHandle = Fs.open(TemplatePath, "r")
local Template = Fs.read(TemplateHandle)
Fs.close(TemplateHandle)

const LoopMarker = "\t\t--@RUNLOOP@"
const LoopStart, LoopEnd = string.find(Template, LoopMarker, 1, true)
assert(LoopStart and LoopEnd, "template has no RUNLOOP marker")
const MarkerStart, MarkerEnd = string.find(Template, Marker, 1, true)
assert(MarkerStart and MarkerEnd, "template has no OPCODES marker")
assert(LoopEnd < MarkerStart or LoopStart > MarkerEnd)

const Header = "-- GENERATED by Tools/Generate/Cpu.luau from Tools/Generate/Cpu.luau.template. Do not edit.\n"

const function Assemble(Loop: string): string
	const WithLoop = string.sub(Template, 1, LoopStart - 1) .. Loop .. string.sub(Template, LoopEnd + 1)
	const OpcodesStart, OpcodesEnd = string.find(WithLoop, Marker, 1, true)
	assert(OpcodesStart and OpcodesEnd)
	const Output = table.concat({ string.sub(WithLoop, 1, OpcodesStart - 1), table.concat(Handlers, "\n"), string.sub(WithLoop, OpcodesEnd + 1) })
	const FirstLineEnd = string.find(Output, "\n", 1, true) :: number
	return table.concat({ string.sub(Output, 1, FirstLineEnd), Header, string.sub(Output, FirstLineEnd + 1) })
end

-- Drop the opcodes that matter least per character until the module fits
const Items = table.clone(InlineItems)
const Cost: { [number]: number } = {}
for _, Item in Items do
	Cost[Item.Opcode] = (OpcodeWeights[Item.Opcode] or 1) / #Item.Code
end
table.sort(Items, function(A, B)
	return A.Opcode < B.Opcode
end)
local Output = Assemble(BuildLoop(Items))
local Dropped = 0
while #Output > MaxModuleLength do
	local Worst = 1
	for Index, Item in Items do
		if Cost[Item.Opcode] < Cost[Items[Worst].Opcode] then
			Worst = Index
		end
	end
	table.remove(Items, Worst)
	Dropped += 1
	Output = Assemble(BuildLoop(Items))
end

const OutputHandle = Fs.open(OutputPath, "w")
Fs.write(OutputHandle, Output)
Fs.close(OutputHandle)
print(`Generated 256 opcode handlers, {#Items} inline ({Dropped} left out to fit), {#Output} characters`)
