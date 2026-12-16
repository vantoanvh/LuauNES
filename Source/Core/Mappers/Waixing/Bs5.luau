--!optimize 2

--[[
	Mapper 286 (BS-5), a port of MesenCE's Bs5: the write address selects 2 KB CHR banks ($8000) and
	8 KB PRG banks ($A000, gated by an address bit chosen by the DIP switches).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x800,
		DipSwitchCount = 2,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, _Value: number)
		const Bank = bit32.rshift(Address, 10) % 0x4
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x8000 then
			Cart.SelectChrPage(Bank, Address % 0x20)
		elseif Register == 0xA000 then
			if bit32.btest(Address, bit32.lshift(1, Cart.GetDipSwitches() + 4)) then
				Cart.SelectPrgPage(Bank, Address % 0x10)
			end
		end
	end

	-- InitMapper
	for Slot = 0, 3 do
		Cart.SelectPrgPage(Slot, -1)
		Cart.SelectChrPage(Slot, -1)
	end

	return {
		WriteRegister = WriteRegister,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
