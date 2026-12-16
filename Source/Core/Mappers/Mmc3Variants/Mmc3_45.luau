--!optimize 2
--!native

--[[
	Mapper 45, a port of MesenCE's MMC3_45: MMC3 multicart with 4 outer registers written in turn at
	$6000-$7FFF (PRG/CHR base and masks) until register 3 bit 6 locks them.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const Registers = Core.State.Registers
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local RegIndex = 0
	const Reg: { number } = table.create(4, 0)
	Reg[0] = 0

	function Core.Init()
		BaseInit()

		-- Famicom Yarou Vol 1 writes to CHR RAM before initializing the registers
		Registers[0] = 0
		Registers[1] = 2
		Registers[2] = 4
		Registers[3] = 5
		Registers[4] = 6
		Registers[5] = 7
		Core.UpdateChrMapping()
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		if not Cart.HasChrRam() then
			Page = bit32.band(Page, bit32.rshift(0xFF, 0x0F - Reg[2] % 0x10))
			Page = bit32.bor(Page, Reg[0], bit32.band(Reg[2], 0xF0) * 0x10)
		end
		Cart.SelectChrPage(Slot, Page, ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Page = bit32.band(Page, bit32.bxor(0x3F, bit32.band(Reg[3], 0x3F)))
		Page = bit32.bor(Page, Reg[1])
		Cart.SelectPrgPage(Slot, Page, MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if not bit32.btest(Reg[3], 0x40) then
				Reg[RegIndex] = Value
				RegIndex = (RegIndex + 1) % 4
			end

			if bit32.btest(Reg[3], 0x40) then
				Cart.RemoveRegisterRange(0x6000, 0x7FFF)
			end
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 3 do
			Write(Reg[Index])
		end
		Write(RegIndex)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 3 do
			Reg[Index] = Read()
		end
		RegIndex = Read()
	end

	const function Reset(_SoftReset: boolean)
		Cart.AddRegisterRange(0x6000, 0x7FFF)
		RegIndex = 0
		for Index = 0, 3 do
			Reg[Index] = 0
		end
		Reg[2] = 0x0F
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
