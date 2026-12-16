--!optimize 2
--!native

--[[
	Mapper 325 (Mali Splash Bomb), a port of MesenCE's MMC3_MaliSB: MMC3 with swapped PRG/CHR page bits
	and register address lines.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseWriteRegister = Core.WriteRegister

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		Cart.SelectChrPage(Slot, bit32.bor(bit32.band(Page, 0xDD), bit32.rshift(bit32.band(Page, 0x20), 4), bit32.band(Page, 0x02) * 16), ChrType)
	end

	function Core.SelectPrgPage(Slot: number, Page: number, MemoryType: number?)
		Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(Page, 0x03), bit32.rshift(bit32.band(Page, 0x08), 1), bit32.band(Page, 0x04) * 2), MemoryType)
	end

	function Core.WriteRegister(Address: number, Value: number)
		local Register: number
		if Address >= 0xC000 then
			Register = bit32.bor(bit32.band(Address, 0xFFFE), bit32.rshift(Address, 2) % 2, bit32.rshift(Address, 3) % 2)
		else
			Register = bit32.bor(bit32.band(Address, 0xFFFE), bit32.rshift(Address, 3) % 2)
		end
		BaseWriteRegister(Register, Value)
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
