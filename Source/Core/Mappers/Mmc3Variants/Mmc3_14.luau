--!optimize 2
--!native

--[[
	Mapper 14 (SL-1632), a port of MesenCE's MMC3_14: an MMC3 that also has a VRC2-style mode (the default)
	with its own PRG/CHR registers and mirroring; $A131 bit 1 selects MMC3 mode and bits 3/5/7 add 256 to
	the MMC3 CHR pages.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseInit = Core.Init
	const BaseUpdateState = Core.UpdateState
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	const VrcChrRegs: { number } = table.create(8, 0)
	VrcChrRegs[0] = 0
	const VrcPrgRegs: { number } = table.create(2, 0)
	VrcPrgRegs[0] = 0
	local VrcMirroring = 0
	local Mode = 0

	function Core.Init()
		Mode = 0
		VrcMirroring = 0
		for Index = 0, 1 do
			VrcPrgRegs[Index] = 0
		end
		for Index = 0, 7 do
			VrcChrRegs[Index] = 0
		end
		BaseInit()
	end

	function Core.UpdateChrMapping()
		const SlotSwap = if bit32.btest(State.Reg8000, 0x80) then 4 else 0
		const OuterBank0 = if bit32.btest(Mode, 0x08) then 0x100 else 0
		const OuterBank1 = if bit32.btest(Mode, 0x20) then 0x100 else 0
		const OuterBank2 = if bit32.btest(Mode, 0x80) then 0x100 else 0
		Cart.SelectChrPage(SlotSwap, OuterBank0 + bit32.band(Registers[0], 0xFE))
		Cart.SelectChrPage(SlotSwap + 1, OuterBank0 + bit32.bor(Registers[0], 0x01))
		Cart.SelectChrPage(SlotSwap + 2, OuterBank0 + bit32.band(Registers[1], 0xFE))
		Cart.SelectChrPage(SlotSwap + 3, OuterBank0 + bit32.bor(Registers[1], 0x01))
		Cart.SelectChrPage(bit32.bxor(4, SlotSwap), OuterBank1 + Registers[2])
		Cart.SelectChrPage(bit32.bxor(5, SlotSwap), OuterBank1 + Registers[3])
		Cart.SelectChrPage(bit32.bxor(6, SlotSwap), OuterBank2 + Registers[4])
		Cart.SelectChrPage(bit32.bxor(7, SlotSwap), OuterBank2 + Registers[5])
	end

	const function UpdateVrcState()
		Cart.SelectPrgPage(0, VrcPrgRegs[0])
		Cart.SelectPrgPage(1, VrcPrgRegs[1])
		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)

		for Index = 0, 7 do
			Cart.SelectChrPage(Index, VrcChrRegs[Index])
		end

		Cart.SetMirroringType(if bit32.btest(VrcMirroring, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address == 0xA131 then
			Mode = Value
		end

		if bit32.btest(Mode, 0x02) then
			BaseUpdateState()
			BaseWriteRegister(Address, Value)
			return
		end

		if Address >= 0xB000 and Address <= 0xEFFF then
			const RegNumber = (bit32.rshift(Address, 12) % 8 - 3) * 2 + bit32.rshift(Address, 1) % 2
			if Address % 2 == 0 then
				VrcChrRegs[RegNumber] = bit32.band(VrcChrRegs[RegNumber], 0xF0) + Value % 0x10
			else
				VrcChrRegs[RegNumber] = bit32.band(VrcChrRegs[RegNumber], 0x0F) + (Value % 0x10) * 0x10
			end
		else
			const Register = bit32.band(Address, 0xF003)
			if Register == 0x8000 then
				VrcPrgRegs[0] = Value
			elseif Register == 0x9000 then
				VrcMirroring = Value
			elseif Register == 0xA000 then
				VrcPrgRegs[1] = Value
			end
		end
		UpdateVrcState()
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		for Index = 0, 1 do
			Write(VrcPrgRegs[Index])
		end
		for Index = 0, 7 do
			Write(VrcChrRegs[Index])
		end
		Write(Mode)
		Write(VrcMirroring)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		for Index = 0, 1 do
			VrcPrgRegs[Index] = Read()
		end
		for Index = 0, 7 do
			VrcChrRegs[Index] = Read()
		end
		Mode = Read()
		VrcMirroring = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
