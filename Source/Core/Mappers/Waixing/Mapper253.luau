--!optimize 2

--[[
	Mapper 253 (Waixing VRC4 clone), a port of MesenCE's Mapper253: VRC4-style 8 KB PRG and 1 KB CHR
	banks where CHR banks 4 and 5 map 2 KB of CHR RAM (unless forced to ROM through bank 0's value), and
	an IRQ counter clocked every 114 CPU cycles.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		ChrRamSize = 0x800,
		ChrRamPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const ChrLow: { number } = table.create(8, 0)
	ChrLow[0] = 0
	const ChrHigh: { number } = table.create(8, 0)
	ChrHigh[0] = 0

	local ForceChrRom = false
	local IrqReloadValue = 0
	local IrqCounter = 0
	local IrqEnabled = false
	local IrqScaler = 0

	const function UpdateChr()
		for Slot = 0, 7 do
			const Low = ChrLow[Slot]
			const Page = Low + ChrHigh[Slot] * 256
			if (Low == 4 or Low == 5) and not ForceChrRom then
				Cart.SelectChrPage(Slot, Page % 0x2, Cartridge.ChrRam)
			else
				Cart.SelectChrPage(Slot, Page)
			end
		end
	end

	const function CpuClock()
		if IrqEnabled then
			IrqScaler += 1
			if IrqScaler >= 114 then
				IrqScaler = 0
				IrqCounter = (IrqCounter + 1) % 0x100
				if IrqCounter == 0 then
					IrqCounter = IrqReloadValue
					Cart.SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0xB000 and Address <= 0xE00C then
			const Slot = (bit32.rshift(bit32.bor(bit32.band(Address, 0x08), bit32.rshift(Address, 8)), 3) + 2) % 0x8
			const Shift = bit32.band(Address, 0x04)
			const Low = bit32.bor(bit32.band(ChrLow[Slot], bit32.rshift(0xF0, Shift)), bit32.lshift(Value, Shift)) % 0x100
			ChrLow[Slot] = Low
			if Slot == 0 then
				if Low == 0xC8 then
					ForceChrRom = false
				elseif Low == 0x88 then
					ForceChrRom = true
				end
			end
			if Shift ~= 0 then
				ChrHigh[Slot] = bit32.rshift(Value, 4)
			end
			UpdateChr()
		elseif Address == 0x8010 then
			Cart.SelectPrgPage(0, Value)
		elseif Address == 0xA010 then
			Cart.SelectPrgPage(1, Value)
		elseif Address == 0x9400 then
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
		elseif Address == 0xF000 then
			IrqReloadValue = bit32.band(IrqReloadValue, 0xF0) + Value % 0x10
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0xF004 then
			IrqReloadValue = IrqReloadValue % 0x10 + Value * 16 % 0x100
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0xF008 then
			IrqCounter = IrqReloadValue
			IrqEnabled = bit32.btest(Value, 0x02)
			IrqScaler = 0
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(ChrLow[Index])
		end
		for Index = 0, 7 do
			Write(ChrHigh[Index])
		end
		Write(if ForceChrRom then 1 else 0)
		Write(IrqReloadValue)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(IrqScaler)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			ChrLow[Index] = Read()
		end
		for Index = 0, 7 do
			ChrHigh[Index] = Read()
		end
		ForceChrRom = Read() ~= 0
		IrqReloadValue = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		IrqScaler = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(2, -2)
	Cart.SelectPrgPage(3, -1)

	return {
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
