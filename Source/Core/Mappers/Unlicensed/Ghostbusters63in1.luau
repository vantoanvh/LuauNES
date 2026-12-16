--!optimize 2
--!native

--[[
	UNIF Ghostbusters63in1, a port of MesenCE's Ghostbusters63in1: two registers selecting the PRG chip,
	16 KB/32 KB PRG banking and mirroring; a missing chip unmaps PRG (open bus).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(2, 0)
	Regs[0] = 0

	const function UpdateState()
		const Reg0 = Regs[0]
		const ChipShift = Reg0 // 0x80
		-- (regs[1] << 5 & 0x20) << (regs[0] >> 7)
		const Chip = Regs[1] % 0x2 * 0x20 * (if ChipShift == 1 then 2 else 1)

		if Chip < ChipShift then
			Cart.RemoveCpuMemoryMapping(0x8000, 0xFFFF)
		else
			Cart.SelectPrgPage(0, bit32.bor(Chip, bit32.band(Reg0, 0x1E), bit32.band(Reg0 // 0x20, Reg0)))
			-- (~regs[0] >> 5 & 0x01): the inverse of bit 5
			Cart.SelectPrgPage(1, bit32.bor(Chip, Reg0 % 0x20, if bit32.btest(Reg0, 0x20) then 0 else 1))
		end

		Cart.SelectChrPage(0, 0)
		Cart.SetMirroringType(if bit32.btest(Reg0, 0x40) then Cartridge.Vertical else Cartridge.Horizontal)
	end

	const function Reset(_SoftReset: boolean)
		Regs[0] = 0
		Regs[1] = 0
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		Regs[Address % 0x2] = Value
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Regs[0])
		Write(Regs[1])
	end

	const function Deserialize(Read: () -> number)
		Regs[0] = Read()
		Regs[1] = Read()
	end

	return {
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
