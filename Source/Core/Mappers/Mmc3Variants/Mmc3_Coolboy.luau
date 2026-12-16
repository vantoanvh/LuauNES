--!optimize 2
--!native

--[[
	Mapper 268 (COOLBOY/MINDKIDS), a port of MesenCE's MMC3_Coolboy (itself from FCEUX): MMC3 with 4 outer
	registers at $6000-$7FFF (PRG/CHR outer banks and masks, GNROM-like modes, lock bit) and 256 KB of
	CHR RAM.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x6000
	Config.ChrRamSize = 0x40000
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(4, 0)
	ExRegs[0] = 0

	-- MesenCE drops the memory type here
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		const Address = Slot * 0x400
		const Mask = bit32.bxor(0xFF, bit32.band(ExRegs[0], 0x80))
		const OuterBits = bit32.band(bit32.band(ExRegs[0], 0x08) * 0x10, bit32.bnot(Mask))
		const SlotAddress = bit32.bxor(if State.ChrMode ~= 0 then 0x1000 else 0, Address)

		if bit32.btest(ExRegs[3], 0x10) then
			if bit32.btest(ExRegs[3], 0x40) and (SlotAddress == 0x0400 or SlotAddress == 0x0C00) then
				Page = bit32.band(Page, 0x7F)
			end

			Page = bit32.bor(bit32.band(Page, 0x80, Mask), OuterBits, bit32.band(ExRegs[2], 0x0F) * 0x08, Slot)
			Cart.SelectChrPage(Slot, Page)
		else
			if bit32.btest(ExRegs[3], 0x40) then
				if SlotAddress == 0x0000 then
					Page = Registers[0]
				elseif SlotAddress == 0x0800 then
					Page = Registers[1]
				elseif SlotAddress == 0x0400 or SlotAddress == 0x0C00 then
					Page = 0
				end
			end

			Cart.SelectChrPage(Slot, bit32.bor(bit32.band(Page, Mask), OuterBits))
		end
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		-- MesenCE's page is a uint16 (-2 is 0xFFFE)
		Page %= 0x10000
		const Address = 0x8000 + Slot * 0x2000
		local Mask = bit32.bxor(
			bit32.bor(0x3F, bit32.band(ExRegs[1], 0x40), bit32.band(ExRegs[1], 0x20) * 4),
			bit32.rshift(bit32.band(ExRegs[0], 0x40), 2),
			bit32.rshift(bit32.band(ExRegs[1], 0x80), 2)
		)
		const Base = bit32.bor(
			bit32.band(ExRegs[0], 0x07),
			bit32.rshift(bit32.band(ExRegs[1], 0x10), 1),
			bit32.band(ExRegs[1], 0x0C) * 4,
			bit32.band(ExRegs[0], 0x30) * 4
		)

		-- MesenCE also clears slot 2 in PRG mode 0, which this condition excludes
		if bit32.btest(ExRegs[3], 0x40) and Page >= 0xFE and State.PrgMode ~= 0 and (Slot == 1 or Slot == 3) then
			Page = 0
		end

		if not bit32.btest(ExRegs[3], 0x10) then
			Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Base * 0x10, bit32.bnot(Mask)), bit32.band(Page, Mask)))
		else
			Mask = bit32.band(Mask, 0xF0)
			const ExtraMask = if bit32.btest(ExRegs[1], 0x02)
				then bit32.bor(bit32.band(ExRegs[3], 0x0C), bit32.rshift(bit32.band(Address, 0x4000), 13))
				else bit32.band(ExRegs[3], 0x0E)

			Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Base * 0x10, bit32.bnot(Mask)), bit32.band(Page, Mask), ExtraMask, Slot % 2))
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if bit32.btest(State.RegA001, 0x80) then
				Cart.WritePrgRam(Address, Value)
			end

			if bit32.band(ExRegs[3], 0x90) ~= 0x80 then
				ExRegs[Address % 4] = Value
				Core.UpdateState()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 3 do
			Write(ExRegs[Index])
		end
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 3 do
			ExRegs[Index] = Read()
		end
	end

	const function Reset(_SoftReset: boolean)
		for Index = 0, 3 do
			ExRegs[Index] = 0
		end
		Core.ResetMmc3()
		Core.UpdateState()
	end

	const Hooks = Core.CreateHooks()
	Hooks.Reset = Reset
	return Hooks
end

return {
	Configure = Configure,
	Create = Create,
}
