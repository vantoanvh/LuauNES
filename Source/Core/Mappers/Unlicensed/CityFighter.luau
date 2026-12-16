--!optimize 2
--!native

--[[
	Mapper 266 (City Fighter IV), a port of MesenCE's CityFighter: 32 KB PRG with an optional 8 KB bank
	at $C000, eight 1 KB CHR banks written a nibble at a time, and a CPU-cycle IRQ counter.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

-- CHR register base index by address bits 12-15 ($A000/$B000/$D000/$E000); address bit 3 adds 1
const ChrRegisterBase = {
	[0xA] = 2,
	[0xB] = 4,
	[0xD] = 0,
	[0xE] = 6,
}

const MirroringTypes = { [0] = Cartridge.Vertical, Cartridge.Horizontal, Cartridge.ScreenAOnly, Cartridge.ScreenBOnly }

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const ChrRegs: { number } = table.create(8, 0)
	ChrRegs[0] = 0

	local PrgReg = 0
	local PrgMode = 0
	local Mirroring = 0
	local IrqEnabled = false
	local IrqCounter = 0

	const function UpdateState()
		-- MesenCE calls SelectPrgPage4x(0x8000, ...): the uint16_t slot math wraps to slot 0
		Cart.SelectPrgPage4x(0, PrgReg)
		if PrgMode == 0 then
			Cart.SelectPrgPage(2, PrgReg)
		end

		for Index = 0, 7 do
			Cart.SelectChrPage(Index, ChrRegs[Index])
		end

		Cart.SetMirroringType(MirroringTypes[Mirroring])
	end

	const function Init()
		PrgReg = 0
		PrgMode = 0
		Mirroring = 0
		IrqCounter = 0
		IrqEnabled = false
		for Index = 0, 7 do
			ChrRegs[Index] = 0
		end

		UpdateState()
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter - 1) % 0x10000
			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF00C)
		const Group = bit32.rshift(Register, 12)

		if Register == 0x9000 then
			PrgReg = bit32.band(Value, 0x0C)
			Mirroring = Value % 0x4
		elseif Register == 0x9004 or Register == 0x9008 or Register == 0x900C then
			-- With address bit 11 set the value goes to the DMC output level ($4011)
			if bit32.btest(Address, 0x800) then
				Cart.WriteCpuBus(0x4011, Value % 0x10 * 8)
			else
				PrgReg = bit32.band(Value, 0x0C)
			end
		elseif Group == 0xC then
			PrgMode = Value % 0x2
		elseif const Base = ChrRegisterBase[Group] then
			const Index = Base + bit32.band(Register, 0x08) // 8
			if bit32.btest(Register, 0x04) then
				ChrRegs[Index] = ChrRegs[Index] % 0x10 + Value % 0x10 * 0x10
			else
				ChrRegs[Index] = bit32.band(ChrRegs[Index], 0xF0) + Value % 0x10
			end
		elseif Register == 0xF000 then
			IrqCounter = bit32.band(IrqCounter, 0x1E0) + Value % 0x10 * 2
		elseif Register == 0xF004 then
			IrqCounter = bit32.band(IrqCounter, 0x1E) + Value % 0x10 * 0x20
		elseif Register == 0xF008 then
			IrqEnabled = bit32.btest(Value, 0x02)
			Cart.ClearIrqSource(ExternalIrq)
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(ChrRegs[Index])
		end
		Write(PrgReg)
		Write(PrgMode)
		Write(Mirroring)
		Write(if IrqEnabled then 1 else 0)
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			ChrRegs[Index] = Read()
		end
		PrgReg = Read()
		PrgMode = Read()
		Mirroring = Read()
		IrqEnabled = Read() ~= 0
		IrqCounter = Read()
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
