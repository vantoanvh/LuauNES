--!optimize 2
--!native

--[[
	Mapper 51 (11-in-1 Ball Games), a port of MesenCE's Bmc51: outer bank and mode registers selecting
	32 KB or 16+16 KB PRG banking, with a PRG ROM bank mapped at $6000.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local Bank = 0
	local Mode = 0

	const function UpdateState()
		const Outer = Bank * 4
		if bit32.btest(Mode, 0x01) then
			Cart.SelectPrgPage4x(0, Outer)
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, bit32.bor(0x23, Outer), Cartridge.PrgRom)
		else
			Cart.SelectPrgPage2x(0, Outer + Mode)
			Cart.SelectPrgPage2x(1, bit32.bor(Outer, 0x0E))
			Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, bit32.bor(0x2F, Outer), Cartridge.PrgRom)
		end

		Cart.SetMirroringType(if Mode == 0x03 then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		Bank = 0
		Mode = 1
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x7FFF then
			Mode = bit32.band(Value // 8, 0x02) + Value // 2 % 0x2
		elseif Address >= 0xC000 and Address <= 0xDFFF then
			Bank = Value % 0x10
			Mode = bit32.band(Value // 8, 0x02) + Mode % 0x2
		else
			Bank = Value % 0x10
		end
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Bank)
		Write(Mode)
	end

	const function Deserialize(Read: () -> number)
		Bank = Read()
		Mode = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
