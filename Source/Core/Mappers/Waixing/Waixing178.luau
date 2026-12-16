--!optimize 2

--[[
	Mapper 178 (Waixing), a port of MesenCE's Waixing178: registers at $4800-$4FFF select 16 KB PRG banks
	(NROM-128/256 and UNROM-like modes), the 8 KB work RAM bank (32 KB) and the mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4800,
		RegisterEnd = 0x4FFF,
		WorkRamSize = 0x8000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(4, 0)
	Regs[0] = 0

	const function UpdateState()
		const SmallBank = bit32.band(Regs[1], 0x07)
		const BigBank = Regs[2] * 8
		if bit32.btest(Regs[0], 0x02) then
			Cart.SelectPrgPage(0, BigBank + SmallBank)
			if bit32.btest(Regs[0], 0x04) then
				Cart.SelectPrgPage(1, BigBank + 0x06 + Regs[1] % 0x2)
			else
				Cart.SelectPrgPage(1, BigBank + 0x07)
			end
		else
			const Bank = BigBank + SmallBank
			if bit32.btest(Regs[0], 0x04) then
				Cart.SelectPrgPage(0, Bank)
				Cart.SelectPrgPage(1, Bank)
			else
				Cart.SelectPrgPage2x(0, Bank)
			end
		end

		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, Regs[3] % 0x4, Cartridge.WorkRam, Cartridge.ReadWrite)
		Cart.SetMirroringType(if bit32.btest(Regs[0], 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function WriteRegister(Address: number, Value: number)
		Regs[Address % 0x4] = Value
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 3 do
			Write(Regs[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 3 do
			Regs[Index] = Read()
		end
	end

	-- InitMapper
	UpdateState()
	Cart.SelectChrPage(0, 0)

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
