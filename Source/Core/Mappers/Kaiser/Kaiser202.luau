--!optimize 2
--!native

--[[
	Mappers 56 and 142 (Kaiser KS202 / KS7032), a port of MesenCE's Kaiser202: four 8 KB PRG registers (the
	fourth optionally mapped at $6000 instead of work RAM) and a 16-bit CPU-cycle IRQ counter counting up to
	$FFFF. Mapper 56 adds high PRG bits, mirroring and 1 KB CHR banks at $F000-$FFFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsMapper56 = Cart.Info.MapperId == 56
	-- PRG registers 0-3 at indices 1-4
	const PrgRegisters: { number } = table.create(4, 0)

	local IrqReloadValue = 0
	local IrqCounter = 0
	local IrqControl = 0
	local SelectedRegister = 0
	local UseRom = false

	const function Init()
		IrqReloadValue = 0
		IrqCounter = 0
		IrqControl = 0
		SelectedRegister = 0
		for Index = 1, 4 do
			PrgRegisters[Index] = 0
		end

		Cart.SelectPrgPage(3, -1)
	end

	const function CpuClock()
		if bit32.btest(IrqControl, 0x02) then
			IrqCounter = (IrqCounter + 1) % 0x10000
			if IrqCounter == 0xFFFF then
				IrqCounter = IrqReloadValue
				IrqControl = bit32.band(IrqControl, 0xFD)
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x8000 then
			IrqReloadValue = bit32.bor(bit32.band(IrqReloadValue, 0xFFF0), Value % 0x10)
		elseif Register == 0x9000 then
			IrqReloadValue = bit32.bor(bit32.band(IrqReloadValue, 0xFF0F), (Value % 0x10) * 0x10)
		elseif Register == 0xA000 then
			IrqReloadValue = bit32.bor(bit32.band(IrqReloadValue, 0xF0FF), (Value % 0x10) * 0x100)
		elseif Register == 0xB000 then
			IrqReloadValue = bit32.bor(bit32.band(IrqReloadValue, 0x0FFF), (Value % 0x10) * 0x1000)
		elseif Register == 0xC000 then
			IrqControl = Value
			if bit32.btest(IrqControl, 0x02) then
				IrqCounter = IrqReloadValue
			end
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xD000 then
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xE000 then
			-- uint8: selecting 0 wraps to $FF (no register)
			SelectedRegister = (Value % 0x8 - 1) % 0x100
		else
			if SelectedRegister <= 3 then
				const Index = SelectedRegister + 1
				PrgRegisters[Index] = bit32.bor(bit32.band(PrgRegisters[Index], 0x10), Value % 0x10)
			elseif SelectedRegister == 4 then
				UseRom = bit32.btest(Value, 0x04)
			end

			if IsMapper56 then
				const Window = bit32.band(Address, 0xFC00)
				if Window == 0xF000 then
					const Index = Address % 0x4 + 1
					PrgRegisters[Index] = bit32.bor(bit32.band(Value, 0x10), PrgRegisters[Index] % 0x10)
				elseif Window == 0xF800 then
					Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Vertical else Cartridge.Horizontal)
				elseif Window == 0xFC00 then
					Cart.SelectChrPage(Address % 0x8, Value)
				end
			end

			if UseRom then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, PrgRegisters[4], Cartridge.PrgRom, Cartridge.Read)
			else
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, Cartridge.WorkRam, Cartridge.ReadWrite)
			end

			Cart.SelectPrgPage(0, PrgRegisters[1])
			Cart.SelectPrgPage(1, PrgRegisters[2])
			Cart.SelectPrgPage(2, PrgRegisters[3])
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqReloadValue)
		Write(IrqCounter)
		Write(IrqControl)
		Write(SelectedRegister)
		Write(if UseRom then 1 else 0)
		for Index = 1, 4 do
			Write(PrgRegisters[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		IrqReloadValue = Read()
		IrqCounter = Read()
		IrqControl = Read()
		SelectedRegister = Read()
		UseRom = Read() ~= 0
		for Index = 1, 4 do
			PrgRegisters[Index] = Read()
		end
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
