--!optimize 2
--!native

--[[
	Mapper 18 (Jaleco SS88006), a port of MesenCE's JalecoSs88006: three switchable 8 KB PRG banks and
	eight 1 KB CHR banks written as nibbles, mirroring, and a CPU-cycle down counter IRQ of 16, 12, 8 or
	4 bits. The $F003 expansion audio is not emulated, as in MesenCE.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1
const IrqMasks = { [0] = 0xFFFF, 0x0FFF, 0x00FF, 0x000F }

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const SetIrqSource = Cart.SetIrqSource
	const PrgBanks: { number } = table.create(3, 0)
	PrgBanks[0] = 0
	const ChrBanks: { number } = table.create(8, 0)
	ChrBanks[0] = 0
	const IrqReloadValue: { number } = table.create(4, 0)
	IrqReloadValue[0] = 0

	local IrqCounter = 0
	local IrqCounterSize = 0
	local IrqEnabled = false
	-- IrqMasks[IrqCounterSize]
	local IrqMask = 0xFFFF

	const function SetIrqCounterSize(Size: number)
		IrqCounterSize = Size
		IrqMask = IrqMasks[Size]
	end

	const function Init()
		for Index = 0, 2 do
			PrgBanks[Index] = 0
		end
		for Index = 0, 7 do
			ChrBanks[Index] = 0
		end
		for Index = 0, 3 do
			IrqReloadValue[Index] = 0
		end
		IrqCounter = 0
		SetIrqCounterSize(0)
		IrqEnabled = false

		Cart.SelectPrgPage(3, -1)
	end

	const function UpdatePrgBank(BankNumber: number, Value: number, UpdateUpperBits: boolean)
		if UpdateUpperBits then
			PrgBanks[BankNumber] = PrgBanks[BankNumber] % 0x10 + Value * 0x10
		else
			PrgBanks[BankNumber] = bit32.band(PrgBanks[BankNumber], 0xF0) + Value
		end
		Cart.SelectPrgPage(BankNumber, PrgBanks[BankNumber])
	end

	const function UpdateChrBank(BankNumber: number, Value: number, UpdateUpperBits: boolean)
		if UpdateUpperBits then
			ChrBanks[BankNumber] = ChrBanks[BankNumber] % 0x10 + Value * 0x10
		else
			ChrBanks[BankNumber] = bit32.band(ChrBanks[BankNumber], 0xF0) + Value
		end
		Cart.SelectChrPage(BankNumber, ChrBanks[BankNumber])
	end

	-- Clocked every CPU cycle (each cycle reads or writes memory)
	const function CpuClock()
		if IrqEnabled then
			const Counter = (bit32.band(IrqCounter, IrqMask) - 1) % 0x10000
			if Counter == 0 then
				SetIrqSource(ExternalIrq)
			end
			IrqCounter = IrqCounter - bit32.band(IrqCounter, IrqMask) + bit32.band(Counter, IrqMask)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const UpdateUpperBits = Address % 0x2 == 1
		const Nibble = Value % 0x10
		const Register = bit32.band(Address, 0xF003)

		if Register == 0x8000 or Register == 0x8001 then
			UpdatePrgBank(0, Nibble, UpdateUpperBits)
		elseif Register == 0x8002 or Register == 0x8003 then
			UpdatePrgBank(1, Nibble, UpdateUpperBits)
		elseif Register == 0x9000 or Register == 0x9001 then
			UpdatePrgBank(2, Nibble, UpdateUpperBits)
		elseif Register >= 0xA000 and Register <= 0xD003 then
			-- $A000-$D003: CHR banks 0-7, two per $1000 page
			UpdateChrBank((bit32.rshift(Register, 12) - 0xA) * 2 + bit32.rshift(Register, 1) % 0x2, Nibble, UpdateUpperBits)
		elseif Register >= 0xE000 and Register <= 0xE003 then
			IrqReloadValue[Address % 0x4] = Nibble
		elseif Register == 0xF000 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqCounter = IrqReloadValue[0] + IrqReloadValue[1] * 0x10 + IrqReloadValue[2] * 0x100 + IrqReloadValue[3] * 0x1000
		elseif Register == 0xF001 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqEnabled = bit32.btest(Nibble, 0x01)
			if bit32.btest(Nibble, 0x08) then
				SetIrqCounterSize(3)
			elseif bit32.btest(Nibble, 0x04) then
				SetIrqCounterSize(2)
			elseif bit32.btest(Nibble, 0x02) then
				SetIrqCounterSize(1)
			else
				SetIrqCounterSize(0)
			end
		elseif Register == 0xF002 then
			const Mirroring = Nibble % 0x4
			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			else
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 2 do
			Write(PrgBanks[Index])
		end
		for Index = 0, 7 do
			Write(ChrBanks[Index])
		end
		for Index = 0, 3 do
			Write(IrqReloadValue[Index])
		end
		Write(IrqCounter)
		Write(IrqCounterSize)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 2 do
			PrgBanks[Index] = Read()
		end
		for Index = 0, 7 do
			ChrBanks[Index] = Read()
		end
		for Index = 0, 3 do
			IrqReloadValue[Index] = Read()
		end
		IrqCounter = Read()
		SetIrqCounterSize(Read())
		IrqEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
