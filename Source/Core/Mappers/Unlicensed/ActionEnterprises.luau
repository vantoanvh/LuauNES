--!optimize 2
--!native

--[[
	Mapper 228 (Action 52 / Cheetahmen II), a port of MesenCE's ActionEnterprises: PRG chip/bank, CHR
	bank and mirroring decoded from the write address (CHR low bits from the value).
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
	const function WriteRegister(Address: number, Value: number)
		local ChipSelect = bit32.rshift(Address, 11) % 0x4

		if ChipSelect == 3 then
			ChipSelect = 2
		end

		const PrgPage = bit32.rshift(Address, 6) % 0x20 + ChipSelect * 0x20
		if bit32.btest(Address, 0x20) then
			Cart.SelectPrgPage(0, PrgPage)
			Cart.SelectPrgPage(1, PrgPage)
		else
			const EvenPage = bit32.band(PrgPage, 0xFE)
			Cart.SelectPrgPage(0, EvenPage)
			Cart.SelectPrgPage(1, EvenPage + 1)
		end

		Cart.SelectChrPage(0, Address % 0x10 * 4 + Value % 0x4)

		Cart.SetMirroringType(if bit32.btest(Address, 0x2000) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		WriteRegister(0x8000, 0)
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
