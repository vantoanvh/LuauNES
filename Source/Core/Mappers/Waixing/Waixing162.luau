--!optimize 2

--[[
	Mapper 162 (Waixing FS304), a port of MesenCE's Waixing162: four registers at $5000-$5FFF combine
	into the 32 KB PRG bank according to the mode bits of the fourth.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(4, 0)
	Regs[0] = 0

	const function UpdateState()
		const Mode = bit32.band(Regs[3], 0x5)
		const OuterBank = bit32.band(Regs[2], 0x0F) * 16
		if Mode == 0 then
			Cart.SelectPrgPage(0, bit32.band(Regs[0], 0x0C) + bit32.band(Regs[1], 0x02) + OuterBank)
		elseif Mode == 1 then
			Cart.SelectPrgPage(0, bit32.band(Regs[0], 0x0C) + OuterBank)
		elseif Mode == 4 then
			Cart.SelectPrgPage(0, bit32.band(Regs[0], 0x0E) + bit32.rshift(Regs[1], 1) % 0x2 + OuterBank)
		else
			Cart.SelectPrgPage(0, bit32.band(Regs[0], 0x0F) + OuterBank)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		Regs[bit32.rshift(Address, 8) % 0x4] = Value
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
	Regs[0] = 3
	Regs[1] = 0
	Regs[2] = 0
	Regs[3] = 7
	Cart.SelectChrPage(0, 0)
	UpdateState()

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
