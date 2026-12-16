--!optimize 2

--[[
	Generates Source/Core/Generated/Cpu.luau: inserts one handler per opcode into Tools/Generate/Cpu.luau.template.
	Each handler is the operand fetch for its addressing mode followed by its operation, matching MesenCE's
	NesCpu opcode and addressing mode tables (FetchOperand + the operation function).

	Usage: lute run Tools/Generate/Cpu.luau
]]

const Fs = require("@lute/fs")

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
	table.insert(Handlers, `\t-- {Operation} {Mode}\n\tfunction Opcodes.Op{Hex}()\n{Fetch}{Lines}\tend\n`)
	table.insert(DispatchEntries, `\t\t[0x{Hex}] = Opcodes.Op{Hex},\n`)
end

table.insert(Handlers, `\tconst Dispatch = \{\n{table.concat(DispatchEntries)}\t}\n`)

const TemplateHandle = Fs.open(TemplatePath, "r")
const Template = Fs.read(TemplateHandle)
Fs.close(TemplateHandle)

const MarkerStart, MarkerEnd = string.find(Template, Marker, 1, true)
assert(MarkerStart and MarkerEnd, "template has no OPCODES marker")

const Header = "-- GENERATED by Tools/Generate/Cpu.luau from Tools/Generate/Cpu.luau.template. Do not edit.\n"
const Output = table.concat({ string.sub(Template, 1, MarkerStart - 1), table.concat(Handlers, "\n"), string.sub(Template, MarkerEnd + 1) })
const FirstLineEnd = string.find(Output, "\n", 1, true) :: number

const OutputHandle = Fs.open(OutputPath, "w")
Fs.write(OutputHandle, table.concat({ string.sub(Output, 1, FirstLineEnd), Header, string.sub(Output, FirstLineEnd + 1) }))
Fs.close(OutputHandle)
print("Generated 256 opcode handlers")
