--!optimize 2
--!native

--[[
	Mapper 116 (Huang-1/SOMARI-P), a port of MesenCE's Mapper116: a mode register at $4100 (address bit 8
	set) switches $8000-$FFFF between VRC2-, MMC3- and MMC1-like register sets, each with its own banks
	and mirroring; the MMC3 mode counts filtered A12 rises (MesenCE's A12Watcher) for its IRQ.

	Design Notes
		The A12 watcher needs every VRAM address change (its low time spans frames), so the PPU runs in
		step with the CPU.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const A12Watcher = require("@Core/Mappers/A12Watcher")

const ExternalIrq = 1
const A12MinDelay = 10

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		RegisterStart = 0x4100,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Vrc2Chr: { number } = table.create(8, 0)
	const Vrc2Prg: { number } = table.create(2, 0)
	const Mmc3Regs: { number } = table.create(10, 0)
	const Mmc1Regs: { number } = table.create(4, 0)

	Vrc2Chr[0] = 0
	Vrc2Prg[0] = 0
	Mmc3Regs[0] = 0
	Mmc1Regs[0] = 0

	const A12 = A12Watcher(A12MinDelay)

	local Mode = 0
	local Vrc2Mirroring = 0
	local Mmc3Ctrl = 0
	local Mmc3Mirroring = 0
	local Mmc1Buffer = 0
	local Mmc1Shift = 0
	local IrqCounter = 0
	local IrqReloadValue = 0
	local IrqReload = false
	local IrqEnabled = false

	const function UpdatePrg()
		const RegisterSet = Mode % 0x4

		if RegisterSet == 0 then
			Cart.SelectPrgPage(0, Vrc2Prg[0])
			Cart.SelectPrgPage(1, Vrc2Prg[1])
			Cart.SelectPrgPage(2, -2)
			Cart.SelectPrgPage(3, -1)
		elseif RegisterSet == 1 then
			const PrgMode = bit32.band(bit32.rshift(Mmc3Ctrl, 5), 0x02)

			Cart.SelectPrgPage(0, Mmc3Regs[6 + PrgMode])
			Cart.SelectPrgPage(1, Mmc3Regs[7])
			Cart.SelectPrgPage(2, Mmc3Regs[6 + bit32.bxor(PrgMode, 0x02)])
			Cart.SelectPrgPage(3, Mmc3Regs[9])
		else
			const Bank = Mmc1Regs[3] % 0x10

			if bit32.btest(Mmc1Regs[0], 0x08) then
				if bit32.btest(Mmc1Regs[0], 0x04) then
					Cart.SelectPrgPage2x(0, Bank * 2)
					Cart.SelectPrgPage2x(1, 0x0F * 2)
				else
					Cart.SelectPrgPage2x(0, 0)
					Cart.SelectPrgPage2x(1, Bank * 2)
				end
			else
				Cart.SelectPrgPage4x(0, bit32.band(Bank, 0xFE) * 2)
			end
		end
	end

	const function UpdateChr()
		const OuterBank = bit32.band(Mode, 0x04) * 0x40
		const RegisterSet = Mode % 0x4

		if RegisterSet == 0 then
			for Index = 0, 7 do
				Cart.SelectChrPage(Index, bit32.bor(OuterBank, Vrc2Chr[Index]))
			end
		elseif RegisterSet == 1 then
			const SlotSwap = if bit32.btest(Mmc3Ctrl, 0x80) then 4 else 0

			Cart.SelectChrPage(bit32.bxor(0, SlotSwap), bit32.bor(OuterBank, bit32.band(Mmc3Regs[0], 0xFE)))
			Cart.SelectChrPage(bit32.bxor(1, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[0], 1))
			Cart.SelectChrPage(bit32.bxor(2, SlotSwap), bit32.bor(OuterBank, bit32.band(Mmc3Regs[1], 0xFE)))
			Cart.SelectChrPage(bit32.bxor(3, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[1], 1))
			Cart.SelectChrPage(bit32.bxor(4, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[2]))
			Cart.SelectChrPage(bit32.bxor(5, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[3]))
			Cart.SelectChrPage(bit32.bxor(6, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[4]))
			Cart.SelectChrPage(bit32.bxor(7, SlotSwap), bit32.bor(OuterBank, Mmc3Regs[5]))
		elseif bit32.btest(Mmc1Regs[0], 0x10) then
			Cart.SelectChrPage4x(0, Mmc1Regs[1] * 4)
			Cart.SelectChrPage4x(1, Mmc1Regs[2] * 4)
		else
			Cart.SelectChrPage8x(0, bit32.band(Mmc1Regs[1], 0xFE) * 4)
		end
	end

	const function UpdateMirroring()
		const RegisterSet = Mode % 0x4

		if RegisterSet == 0 then
			Cart.SetMirroringType(if bit32.btest(Vrc2Mirroring, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif RegisterSet == 1 then
			Cart.SetMirroringType(if bit32.btest(Mmc3Mirroring, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		else
			const Mirroring = Mmc1Regs[0] % 0x4

			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.Vertical)
			else
				Cart.SetMirroringType(Cartridge.Horizontal)
			end
		end
	end

	const function UpdateState()
		UpdatePrg()
		UpdateChr()
		UpdateMirroring()
	end

	const function Init()
		Mode = 0

		-- MesenCE stores -1, -4, ... in uint8 registers
		Vrc2Chr[0] = 0xFF
		Vrc2Chr[1] = 0xFF
		Vrc2Chr[2] = 0xFF
		Vrc2Chr[3] = 0xFF
		Vrc2Chr[4] = 4
		Vrc2Chr[5] = 5
		Vrc2Chr[6] = 6
		Vrc2Chr[7] = 7
		Vrc2Prg[0] = 0
		Vrc2Prg[1] = 1
		Vrc2Mirroring = 0

		Mmc3Regs[0] = 0
		Mmc3Regs[1] = 2
		Mmc3Regs[2] = 4
		Mmc3Regs[3] = 5
		Mmc3Regs[4] = 6
		Mmc3Regs[5] = 7
		Mmc3Regs[6] = 0xFC
		Mmc3Regs[7] = 0xFD
		Mmc3Regs[8] = 0xFE
		Mmc3Regs[9] = 0xFF
		Mmc3Ctrl = 0
		Mmc3Mirroring = 0
		IrqCounter = 0
		IrqReloadValue = 0
		IrqEnabled = false
		IrqReload = false

		Mmc1Regs[0] = 0x0C
		Mmc1Regs[1] = 0
		Mmc1Regs[2] = 0
		Mmc1Regs[3] = 0
		Mmc1Buffer = 0
		Mmc1Shift = 0

		UpdateState()
	end

	const function VramAddressChange(Address: number)
		if Mode % 0x4 ~= 1 then
			return
		end

		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) then
			if IrqCounter == 0 or IrqReload then
				IrqCounter = IrqReloadValue
			else
				IrqCounter -= 1
			end

			if IrqCounter == 0 and IrqEnabled then
				Cart.SetIrqSource(ExternalIrq)
			end

			IrqReload = false
		end
	end

	const function WriteVrc2Register(Address: number, Value: number)
		if Address >= 0xB000 and Address <= 0xE003 then
			const RegIndex = (bit32.rshift(bit32.bor(bit32.band(Address, 0x02), bit32.rshift(Address, 10)), 1) + 2) % 0x8
			const NibbleShift = Address % 0x2 * 4

			Vrc2Chr[RegIndex] = bit32.bor(bit32.band(Vrc2Chr[RegIndex], bit32.rshift(0xF0, NibbleShift)), bit32.lshift(Value % 0x10, NibbleShift))
			UpdateChr()
		else
			const Register = bit32.band(Address, 0xF000)

			if Register == 0x8000 then
				Vrc2Prg[0] = Value
				UpdatePrg()
			elseif Register == 0xA000 then
				Vrc2Prg[1] = Value
				UpdatePrg()
			elseif Register == 0x9000 then
				Vrc2Mirroring = Value
				UpdateMirroring()
			end
		end
	end

	const function WriteMmc3Register(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)

		if Register == 0x8000 then
			Mmc3Ctrl = Value
			UpdateState()
		elseif Register == 0x8001 then
			Mmc3Regs[Mmc3Ctrl % 0x8] = Value
			UpdateState()
		elseif Register == 0xA000 then
			Mmc3Mirroring = Value
			UpdateState()
		elseif Register == 0xC000 then
			IrqReloadValue = Value
		elseif Register == 0xC001 then
			IrqReload = true
		elseif Register == 0xE000 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqEnabled = false
		elseif Register == 0xE001 then
			IrqEnabled = true
		end
	end

	const function WriteMmc1Register(Address: number, Value: number)
		if bit32.btest(Value, 0x80) then
			Mmc1Regs[0] = bit32.bor(Mmc1Regs[0], 0x0C)
			Mmc1Buffer = 0
			Mmc1Shift = 0
			UpdateState()
		else
			const RegIndex = bit32.rshift(Address, 13) - 4

			Mmc1Buffer = bit32.bor(Mmc1Buffer, bit32.lshift(Value % 0x2, Mmc1Shift))
			Mmc1Shift += 1

			if Mmc1Shift == 5 then
				Mmc1Regs[RegIndex] = Mmc1Buffer
				Mmc1Buffer = 0
				Mmc1Shift = 0
				UpdateState()
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if bit32.band(Address, 0x4100) == 0x4100 then
				Mode = Value

				if bit32.btest(Address, 0x01) then
					Mmc1Regs[0] = 0x0C
					Mmc1Regs[3] = 0
					Mmc1Buffer = 0
					Mmc1Shift = 0
				end

				UpdateState()
			end
		else
			const RegisterSet = Mode % 0x4

			if RegisterSet == 0 then
				WriteVrc2Register(Address, Value)
			elseif RegisterSet == 1 then
				WriteMmc3Register(Address, Value)
			else
				WriteMmc1Register(Address, Value)
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		A12.Serialize(Write)

		for Index = 0, 7 do
			Write(Vrc2Chr[Index])
		end

		for Index = 0, 1 do
			Write(Vrc2Prg[Index])
		end

		for Index = 0, 9 do
			Write(Mmc3Regs[Index])
		end

		for Index = 0, 3 do
			Write(Mmc1Regs[Index])
		end

		Write(Mode)
		Write(Vrc2Mirroring)
		Write(Mmc3Ctrl)
		Write(Mmc3Mirroring)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(if IrqReload then 1 else 0)
		Write(IrqReloadValue)
		Write(Mmc1Buffer)
		Write(Mmc1Shift)
	end

	const function Deserialize(Read: () -> number)
		A12.Deserialize(Read)

		for Index = 0, 7 do
			Vrc2Chr[Index] = Read()
		end

		for Index = 0, 1 do
			Vrc2Prg[Index] = Read()
		end

		for Index = 0, 9 do
			Mmc3Regs[Index] = Read()
		end

		for Index = 0, 3 do
			Mmc1Regs[Index] = Read()
		end

		Mode = Read()
		Vrc2Mirroring = Read()
		Mmc3Ctrl = Read()
		Mmc3Mirroring = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		IrqReload = Read() ~= 0
		IrqReloadValue = Read()
		Mmc1Buffer = Read()
		Mmc1Shift = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
