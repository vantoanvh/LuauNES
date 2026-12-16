--!optimize 2

--[[
	Mapper 522 (LH10), a port of MesenCE's Lh10: MMC3-like indexed registers select two 8 KB PRG banks;
	$6000 shows the second-last PRG bank and $C000-$DFFF is work RAM.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Regs: { number } = table.create(8, 0)
	Regs[0] = 0

	local CurrentRegister = 0

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, -2, Cartridge.PrgRom)
		Cart.SelectPrgPage(0, Regs[6])
		Cart.SelectPrgPage(1, Regs[7])
		Cart.SelectPrgPage(2, 0, Cartridge.WorkRam)
		Cart.SelectPrgPage(3, -1)
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			CurrentRegister = bit32.band(Value, 0x07)
		elseif Register == 0x8001 then
			Regs[CurrentRegister] = Value
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(Regs[Index])
		end
		Write(CurrentRegister)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			Regs[Index] = Read()
		end
		CurrentRegister = Read()
	end

	-- InitMapper
	Cart.SelectChrPage(0, 0)
	Cart.RemoveRegisterRange(0xC000, 0xDFFF)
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
