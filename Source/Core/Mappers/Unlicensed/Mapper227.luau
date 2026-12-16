--!optimize 2
--!native

--[[
	Mapper 227 (1200-in-1 and similar multicarts), a port of MesenCE's Mapper227: the address selects the
	PRG bank, the PRG mode (32 KB, 16 KB mirrored, or UNROM-like with a fixed last bank) and the mirroring.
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
	const function WriteRegister(Address: number, _Value: number)
		const PrgBank = bit32.rshift(Address, 2) % 0x20 + bit32.rshift(bit32.band(Address, 0x100), 3)
		const SFlag = bit32.btest(Address, 0x01)
		const LFlag = bit32.btest(Address, 0x200)
		const PrgMode = bit32.btest(Address, 0x80)

		if PrgMode then
			if SFlag then
				Cart.SelectPrgPage2x(0, bit32.band(PrgBank, 0xFE))
			else
				Cart.SelectPrgPage(0, PrgBank)
				Cart.SelectPrgPage(1, PrgBank)
			end
		else
			Cart.SelectPrgPage(0, if SFlag then bit32.band(PrgBank, 0x3E) else PrgBank)
			Cart.SelectPrgPage(1, if LFlag then bit32.bor(PrgBank, 0x07) else bit32.band(PrgBank, 0x38))
		end

		Cart.SetMirroringType(if bit32.btest(Address, 0x02) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		WriteRegister(0x8000, 0)
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
