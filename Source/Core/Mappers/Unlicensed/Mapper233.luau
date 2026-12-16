--!optimize 2
--!native

--[[
	Mapper 233 (42-in-1 reset-based multicarts), a port of MesenCE's Mapper233 (a Mapper226 subclass): PRG
	bank bit 5 comes from a flip-flop toggled by each soft reset.
]]

const Cartridge = require("@Core/Cartridge")
const Mapper226 = require("./Mapper226")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mapper226.NewCore(Cart)
	const Registers = Core.Registers
	const BaseReset = Core.Reset
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ResetBit = 0

	function Core.GetPrgPage(): number
		return Registers[0] % 0x20 + ResetBit * 0x20 + Registers[1] % 0x2 * 0x40
	end

	function Core.Reset(SoftReset: boolean)
		BaseReset(SoftReset)

		if SoftReset then
			ResetBit = bit32.bxor(ResetBit, 0x01)
			Core.UpdatePrg()
		else
			ResetBit = 0
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ResetBit)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ResetBit = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mapper226.Configure,
	Create = Create,
}
