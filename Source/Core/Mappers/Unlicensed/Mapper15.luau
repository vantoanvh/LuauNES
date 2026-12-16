--!optimize 2
--!native

--[[
	Mapper 15 (100-in-1 Contra Function 16), a port of MesenCE's Mapper15: four PRG banking modes selected
	by the address, with CHR RAM write-protected in modes 0 and 3.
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
	const function WriteRegister(Address: number, Value: number)
		Cart.SetMirroringType(if bit32.btest(Value, 0x40) then Cartridge.Horizontal else Cartridge.Vertical)

		const SubBank = Value // 0x80
		const Mode = Address % 0x4

		local Bank = (Value % 0x80) * 2

		Cart.SetPpuMemoryMapping(0, 0x1FFF, 0, Cartridge.ChrDefault, if Mode == 0 or Mode == 3 then Cartridge.Read else Cartridge.ReadWrite)

		if Mode == 0 then
			Cart.SelectPrgPage(0, bit32.bxor(Bank, SubBank))
			Cart.SelectPrgPage(1, bit32.bxor(Bank + 1, SubBank))
			Cart.SelectPrgPage(2, bit32.bxor(Bank + 2, SubBank))
			Cart.SelectPrgPage(3, bit32.bxor(Bank + 3, SubBank))
		elseif Mode == 2 then
			Bank = bit32.bor(Bank, SubBank)
			Cart.SelectPrgPage(0, Bank)
			Cart.SelectPrgPage(1, Bank)
			Cart.SelectPrgPage(2, Bank)
			Cart.SelectPrgPage(3, Bank)
		else
			Bank = bit32.bor(Bank, SubBank)
			Cart.SelectPrgPage(0, Bank)
			Cart.SelectPrgPage(1, Bank + 1)
			Bank = bit32.bor(if Mode == 3 then Bank else bit32.bor(Bank, 0x0E), SubBank)
			Cart.SelectPrgPage(2, Bank)
			Cart.SelectPrgPage(3, Bank + 1)
		end
	end

	const function Init()
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		WriteRegister(0x8000, 0)
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
