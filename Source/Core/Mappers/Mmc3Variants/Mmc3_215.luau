--!optimize 2
--!native

--[[
	Mapper 215 (UNL-8237), a port of MesenCE's MMC3_215: MMC3 with scrambled register addresses and index
	(8 tables chosen at $5007), outer PRG/CHR banks at $5000/$5001 and 16/32 KB PRG modes.

	NewCore returns the MMC3 core with these overrides and the ExRegs table, for Unl8237A (MesenCE derives it
	from MMC3_215).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

-- MesenCE's _lutReg[8][8] and _lutAddr[8][8], row-major. MesenCE reads past them for $5007 values of 8 or
-- more (undefined behavior); those read 0 here.
const LutReg = {
	[0] = 0, 1, 2, 3, 4, 5, 6, 7,
	0, 2, 6, 1, 7, 3, 4, 5,
	0, 5, 4, 1, 7, 2, 6, 3,
	0, 6, 3, 7, 5, 2, 4, 1,
	0, 2, 5, 3, 6, 1, 7, 4,
	0, 1, 2, 3, 4, 5, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
}
const LutAddr = {
	[0] = 0, 1, 2, 3, 4, 5, 6, 7,
	3, 2, 0, 4, 1, 5, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
	5, 0, 1, 2, 3, 7, 6, 4,
	3, 1, 0, 5, 2, 4, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
	0, 1, 2, 3, 4, 5, 6, 7,
}

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x5000
	Config.RegisterEnd = 0xFFFF
	return Config
end

const function NewCore(Cart: Cartridge.Cart): (Mmc3.Core, { number })
	const Core = Mmc3.NewCore(Cart)
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(3, 0)
	ExRegs[0] = 0

	function Core.Init()
		ExRegs[0] = 0
		ExRegs[1] = 3
		ExRegs[2] = 0
		BaseInit()
	end

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		const OuterBank = bit32.band(ExRegs[1], 0x0C) * 0x40
		if bit32.btest(ExRegs[0], 0x40) then
			Cart.SelectChrPage(Slot, bit32.bor(OuterBank, bit32.band(Page, 0x7F), bit32.band(ExRegs[1], 0x20) * 0x04), ChrType)
		else
			Cart.SelectChrPage(Slot, bit32.bor(OuterBank, Page), ChrType)
		end
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		local SBank = 0
		local Bank = 0
		local Mask: number

		if bit32.btest(ExRegs[0], 0x40) then
			Mask = 0x0F
			SBank = bit32.band(ExRegs[1], 0x10)
			if bit32.btest(ExRegs[0], 0x80) then
				Bank = bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x10, bit32.band(ExRegs[0], 0x07), bit32.rshift(SBank, 1))
			end
		else
			Mask = 0x1F
			if bit32.btest(ExRegs[0], 0x80) then
				Bank = bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x10, bit32.band(ExRegs[0], 0x0F))
			end
		end

		if bit32.btest(ExRegs[0], 0x80) then
			Bank *= 2
			if bit32.btest(ExRegs[0], 0x20) then
				Cart.SelectPrgPage(0, Bank)
				Cart.SelectPrgPage(1, Bank + 1)
				Cart.SelectPrgPage(2, Bank + 2)
				Cart.SelectPrgPage(3, Bank + 3)
			else
				Cart.SelectPrgPage(0, Bank)
				Cart.SelectPrgPage(1, Bank + 1)
				Cart.SelectPrgPage(2, Bank)
				Cart.SelectPrgPage(3, Bank + 1)
			end
		else
			Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x20, bit32.band(Page, Mask), SBank))
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if Address == 0x5000 then
				ExRegs[0] = Value
				Core.UpdateState()
			elseif Address == 0x5001 then
				ExRegs[1] = Value
				Core.UpdateState()
			elseif Address == 0x5007 then
				ExRegs[2] = Value
			end
			return
		end

		const LutValue = LutAddr[ExRegs[2] * 8 + bit32.bor(bit32.band(bit32.rshift(Address, 12), 0x06), Address % 2)] or 0
		const Register = bit32.bor(LutValue % 2, bit32.band(LutValue, 0x06) * 0x1000, 0x8000)
		if LutValue == 0 then
			Value = bit32.band(Value, 0xC0) + (LutReg[ExRegs[2] * 8 + Value % 8] or 0)
		end
		BaseWriteRegister(Register, Value)
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 2 do
			Write(ExRegs[Index])
		end
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 2 do
			ExRegs[Index] = Read()
		end
	end

	return Core, ExRegs
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = NewCore(Cart)
	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
	NewCore = NewCore,
}
