--!optimize 2

--[[
	Mapper 252 (Waixing VRC4 clone), a port of MesenCE's Waixing252: 8 KB PRG and 1 KB CHR banks (CHR
	always writable) and a VRC IRQ.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const NewVrcIrq = require("@Core/Mappers/Konami/VrcIrq")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const ChrRegs: { number } = table.create(8, 0)
	const Irq = NewVrcIrq(Cart)

	ChrRegs[0] = 0

	const function UpdateState()
		for Slot = 0, 7 do
			-- CHR is writable (as in Nestopia; removes visual glitches)
			Cart.SetPpuMemoryMapping(0x400 * Slot, 0x400 * Slot + 0x3FF, ChrRegs[Slot], Cartridge.ChrDefault, Cartridge.ReadWrite)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x8FFF then
			Cart.SelectPrgPage(0, Value)
		elseif Address >= 0xA000 and Address <= 0xAFFF then
			Cart.SelectPrgPage(1, Value)
		elseif Address >= 0xB000 and Address <= 0xEFFF then
			const Shift = bit32.band(Address, 0x4)
			const Bank = bit32.bor(bit32.band(bit32.rshift(Address - 0xB000, 1), 0x1800), bit32.band(bit32.lshift(Address, 7), 0x0400)) // 0x400
			ChrRegs[Bank] = bit32.bor(bit32.band(ChrRegs[Bank], bit32.rshift(0xF0, Shift)), bit32.lshift(Value % 0x10, Shift))
			UpdateState()
		else
			const Register = bit32.band(Address, 0xF00C)
			if Register == 0xF000 then
				Irq.SetReloadValueNibble(Value, false)
			elseif Register == 0xF004 then
				Irq.SetReloadValueNibble(Value, true)
			elseif Register == 0xF008 then
				Irq.SetControlValue(Value)
			elseif Register == 0xF00C then
				Irq.AcknowledgeIrq()
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Irq.Serialize(Write)
		for Index = 0, 7 do
			Write(ChrRegs[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		Irq.Deserialize(Read)
		for Index = 0, 7 do
			ChrRegs[Index] = Read()
		end
	end

	-- InitMapper
	Cart.SelectPrgPage(2, -2)
	Cart.SelectPrgPage(3, -1)

	return {
		WriteRegister = WriteRegister,
		CpuClock = Irq.ProcessCpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
