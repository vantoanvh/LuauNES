--!optimize 2
--!native

--[[
	Mapper 284 (UNL-DripGame), a port of MesenCE's UnlDripGame: 16 KB PRG and 2 KB CHR banking, a CPU-cycle
	IRQ timer, two FIFO sound channels (UnlDripGameAudio) and extended attributes
	(a 2-bit palette per nametable tile, from two 1 KB tables written at $C000-$FFFF).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewChannel = require("./UnlDripGameAudio")

const ExternalIrq = 1
const RenderingRead = 0

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x800,
		AllowRegisterRead = true,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
		DipSwitchCount = 1,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Channel0 = NewChannel(Cart)
	const Channel1 = NewChannel(Cart)
	const ClockChannel0 = Channel0.Clock
	const ClockChannel1 = Channel1.Clock
	-- The two 1 KB extended attribute tables, back to back
	const ExtendedAttributes = buffer.create(0x800)
	const InternalReadVram = Cart.InternalReadVram

	local LowByteIrqCounter = 0
	local IrqCounter = 0
	local LastNametableFetchAddress = 0
	local IrqEnabled = false
	local ExtAttributesEnabled = false
	local WramWriteEnabled = false

	const function UpdateWorkRamState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam, if WramWriteEnabled then Cartridge.ReadWrite else Cartridge.Read)
	end

	const function Init()
		LowByteIrqCounter = 0
		IrqCounter = 0
		IrqEnabled = false
		ExtAttributesEnabled = false
		WramWriteEnabled = false
		LastNametableFetchAddress = 0

		Cart.SelectPrgPage(1, -1)

		Cart.AddRegisterRange(0x4800, 0x5FFF, Cartridge.RegisterRead)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	const function CpuClock()
		if IrqEnabled and IrqCounter > 0 then
			IrqCounter -= 1
			if IrqCounter == 0 then
				-- The timer stops at zero and asserts /IRQ
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end

		ClockChannel0()
		ClockChannel1()
	end

	const function ReadVram(Address: number, OperationType: number): number
		if ExtAttributesEnabled and OperationType == RenderingRead and Address >= 0x2000 then
			if Address % 0x400 < 0x3C0 then
				-- Nametable fetch
				LastNametableFetchAddress = Address % 0x400
			else
				-- Attribute fetch: the tile's palette in all four positions, whatever the shift
				const Mirroring = Cart.GetMirroringType()
				local Bank = 0
				if Mirroring == Cartridge.ScreenBOnly then
					Bank = 1
				elseif Mirroring == Cartridge.Horizontal then
					Bank = if bit32.btest(Address, 0x800) then 1 else 0
				elseif Mirroring == Cartridge.Vertical then
					Bank = if bit32.btest(Address, 0x400) then 1 else 0
				end

				const Value = buffer.readu8(ExtendedAttributes, Bank * 0x400 + LastNametableFetchAddress) % 0x4
				return Value * 0x55
			end
		end
		return InternalReadVram(Address)
	end

	-- No PPU-driven IRQ; the extended attribute state changes only on register writes, which sync the PPU
	const function GetDotsUntilIrq(): number
		return math.huge
	end

	const function ReadRegister(Address: number): number
		const Register = bit32.band(Address, 0x5800)
		if Register == 0x4800 then
			return (if Cart.GetDipSwitches() ~= 0 then 0x80 else 0) + 0x64
		elseif Register == 0x5000 then
			return Channel0.ReadRegister()
		elseif Register == 0x5800 then
			return Channel1.ReadRegister()
		end
		return 0
	end

	const function WriteRegister(Address: number, Value: number)
		if Address > 0xBFFF then
			-- Attribute memory at $C000-$C7FF, mirrored through $FFFF
			buffer.writeu8(ExtendedAttributes, Address % 0x800, Value)
			return
		end

		const Register = bit32.band(Address, 0x800F)
		if Register <= 0x8003 then
			Channel0.WriteRegister(Address, Value)
		elseif Register <= 0x8007 then
			Channel1.WriteRegister(Address, Value)
		elseif Register == 0x8008 then
			LowByteIrqCounter = Value
		elseif Register == 0x8009 then
			-- The low byte is buffered until the high byte write; writing acknowledges the IRQ
			IrqCounter = bit32.lshift(Value % 0x80, 8) + LowByteIrqCounter
			IrqEnabled = bit32.btest(Value, 0x80)
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0x800A then
			const Mirroring = Value % 0x4
			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			else
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			end
			ExtAttributesEnabled = bit32.btest(Value, 0x04)
			WramWriteEnabled = bit32.btest(Value, 0x08)
			UpdateWorkRamState()
		elseif Register == 0x800B then
			Cart.SelectPrgPage(0, Value % 0x10)
		elseif Register == 0x800C then
			Cart.SelectChrPage(0, Value % 0x10)
		elseif Register == 0x800D then
			Cart.SelectChrPage(1, Value % 0x10)
		elseif Register == 0x800E then
			Cart.SelectChrPage(2, Value % 0x10)
		else
			Cart.SelectChrPage(3, Value % 0x10)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 0x7FF do
			Write(buffer.readu8(ExtendedAttributes, Index))
		end
		Channel0.Serialize(Write)
		Channel1.Serialize(Write)

		Write(LowByteIrqCounter)
		Write(IrqCounter)
		Write(LastNametableFetchAddress)
		Write(if IrqEnabled then 1 else 0)
		Write(if ExtAttributesEnabled then 1 else 0)
		Write(if WramWriteEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 0x7FF do
			buffer.writeu8(ExtendedAttributes, Index, Read())
		end
		Channel0.Deserialize(Read)
		Channel1.Deserialize(Read)

		LowByteIrqCounter = Read()
		IrqCounter = Read()
		LastNametableFetchAddress = Read()
		IrqEnabled = Read() ~= 0
		ExtAttributesEnabled = Read() ~= 0
		WramWriteEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		ReadVram = ReadVram,
		GetDotsUntilIrq = GetDotsUntilIrq,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
