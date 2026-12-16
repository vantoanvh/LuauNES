--!optimize 2
--!native

--[[
	Mapper 298 (UNL-TF1201), a port of MesenCE's Tf1201: VRC-like nibble-written 1 KB CHR banks, two 8 KB PRG
	banks with a swap mode, and an 8-bit IRQ counter clocked every 341/3 CPU cycles (a scanline).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- CHR registers 0-7 at indices 1-8
	const ChrRegisters: { number } = table.create(8, 0)

	local PrgRegister0 = 0
	local PrgRegister1 = 0
	local SwapPrg = false
	local IrqCounter = 0
	local IrqReloadValue = 0
	local IrqScaler = 0
	local IrqEnabled = false

	const function UpdateChr()
		for Slot = 0, 7 do
			Cart.SelectChrPage(Slot, ChrRegisters[Slot + 1])
		end
	end

	const function UpdatePrg()
		if SwapPrg then
			Cart.SelectPrgPage(0, -2)
			Cart.SelectPrgPage(2, PrgRegister0)
		else
			Cart.SelectPrgPage(0, PrgRegister0)
			Cart.SelectPrgPage(2, -2)
		end
		Cart.SelectPrgPage(1, PrgRegister1)
		Cart.SelectPrgPage(3, -1)
	end

	const function Init()
		PrgRegister0 = 0
		PrgRegister1 = 0
		for Index = 1, 8 do
			ChrRegisters[Index] = 0
		end
		SwapPrg = false

		IrqCounter = 0
		IrqReloadValue = 0
		IrqScaler = 0
		IrqEnabled = false

		UpdateChr()
		UpdatePrg()
	end

	const function CpuClock()
		if IrqEnabled then
			IrqScaler -= 3
			if IrqScaler <= 0 then
				IrqScaler += 341
				IrqCounter = (IrqCounter + 1) % 0x100
				if IrqCounter == 0 then
					Cart.SetIrqSource(ExternalIrq)
				end
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		-- Address bits 2-3 fold into bits 0-1
		const Register = bit32.bor(bit32.band(Address, 0xF003), bit32.rshift(bit32.band(Address, 0x0C), 2))
		if Register >= 0xB000 and Register <= 0xE003 then
			const Slot = bit32.bor(bit32.rshift(Register, 11) - 6, Register % 0x2) % 0x8
			const Shift = bit32.band(Register, 0x02) * 2
			const Index = Slot + 1
			ChrRegisters[Index] = bit32.bor(bit32.band(ChrRegisters[Index], bit32.rshift(0xF0, Shift)), bit32.lshift(Value % 0x10, Shift))
			UpdateChr()
		elseif Register == 0x8000 then
			PrgRegister0 = Value
			UpdatePrg()
		elseif Register == 0xA000 then
			PrgRegister1 = Value
			UpdatePrg()
		elseif Register == 0x9000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0x9001 then
			SwapPrg = Value % 0x4 ~= 0
			UpdatePrg()
		elseif Register == 0xF000 then
			IrqReloadValue = bit32.band(IrqReloadValue, 0xF0) + Value % 0x10
		elseif Register == 0xF002 then
			IrqReloadValue = IrqReloadValue % 0x10 + bit32.lshift(Value, 4) % 0x100
		elseif Register == 0xF001 then
			IrqEnabled = bit32.band(Value, 0x02) == 0x02
			if IrqEnabled then
				IrqScaler = 341
				IrqCounter = IrqReloadValue
			end
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xF003 then
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgRegister0)
		Write(PrgRegister1)
		for Index = 1, 8 do
			Write(ChrRegisters[Index])
		end
		Write(if SwapPrg then 1 else 0)
		Write(IrqCounter)
		Write(IrqReloadValue)
		Write(IrqScaler)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		PrgRegister0 = Read()
		PrgRegister1 = Read()
		for Index = 1, 8 do
			ChrRegisters[Index] = Read()
		end
		SwapPrg = Read() ~= 0
		IrqCounter = Read()
		IrqReloadValue = Read()
		IrqScaler = Read()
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
