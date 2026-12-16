--!optimize 2
--!native

--[[
	Mapper 126, a port of MesenCE's MMC3_126: MMC3 multicart with 4 outer registers at $6000-$7FFF (PRG/CHR
	outer banks and masks, NROM-style PRG modes, CNROM-style CHR mode).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseInit = Core.Init
	const BaseUpdateChrMapping = Core.UpdateChrMapping
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const ExRegs: { number } = table.create(4, 0)
	ExRegs[0] = 0

	const function GetChrOuterBank(): number
		const Reg = ExRegs[0]
		return bit32.bor(
			bit32.band(bit32.bnot(Reg), 0x80, ExRegs[2]),
			bit32.band(Reg * 0x10, 0x80, Reg),
			bit32.band(Reg * 0x08, 0x100),
			bit32.band(Reg * 0x20, 0x200)
		)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		const Reg = ExRegs[0]
		Page = bit32.band(Page, bit32.bor(bit32.band(bit32.rshift(bit32.bnot(Reg), 2), 0x10), 0x0F))
		Page = bit32.bor(Page, bit32.band(Reg, bit32.bor(0x06, bit32.rshift(bit32.band(Reg, 0x40), 6))) * 0x10, bit32.band(Reg, 0x10) * 0x08)

		const Mode = ExRegs[3] % 4
		if Mode == 0 then
			Cart.SelectPrgPage(Slot, Page, MemoryType)
		elseif State.PrgMode * 2 == Slot then
			if Mode == 3 then
				Cart.SelectPrgPage(0, Page, MemoryType)
				Cart.SelectPrgPage(1, Page + 1, MemoryType)
				Cart.SelectPrgPage(2, Page + 2, MemoryType)
				Cart.SelectPrgPage(3, Page + 3, MemoryType)
			else
				Cart.SelectPrgPage(0, Page, MemoryType)
				Cart.SelectPrgPage(1, Page + 1, MemoryType)
				Cart.SelectPrgPage(2, Page, MemoryType)
				Cart.SelectPrgPage(3, Page + 1, MemoryType)
			end
		end
	end

	-- MesenCE drops the memory type here; its page mask is (reg0 & 0x80) - 1
	function Core.SelectChrPage(Slot: number, Page: number, _ChrType: number?)
		if not bit32.btest(ExRegs[3], 0x10) then
			Cart.SelectChrPage(Slot, bit32.bor(GetChrOuterBank(), bit32.band(Page, if bit32.btest(ExRegs[0], 0x80) then 0x7F else 0xFFFF)))
		end
	end

	function Core.Init()
		BaseInit()
		for Index = 0, 3 do
			ExRegs[Index] = 0
		end
		Cart.AddRegisterRange(0x6000, 0x8000, Cartridge.RegisterWrite)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 then
			BaseWriteRegister(Address, Value)
			return
		end

		const Index = Address % 4
		if Index == 1 or Index == 2 or ((Index == 0 or Index == 3) and not bit32.btest(ExRegs[3], 0x80)) then
			if ExRegs[Index] ~= Value then
				ExRegs[Index] = Value

				if bit32.btest(ExRegs[3], 0x10) then
					const Page = bit32.bor(GetChrOuterBank(), bit32.band(ExRegs[2], 0x0F) * 0x08)
					for Slot = 0, 7 do
						Cart.SelectChrPage(Slot, Page + Slot)
					end
				else
					BaseUpdateChrMapping()
				end

				BaseUpdatePrgMapping()
			end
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

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
