--!optimize 2
--!native

--[[
	UNIF UNL-8237A (mapper 215.1), a port of MesenCE's Unl8237A: MMC3_215 with a larger outer PRG/CHR bank
	(an extra bit from $5001).
]]

const Cartridge = require("@Core/Cartridge")
const Mapper215 = require("./Mmc3_215")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core, ExRegs = Mapper215.NewCore(Cart)

	function Core.SelectChrPage(Slot: number, Page: number, ChrType: number?)
		const OuterBank = bit32.band(ExRegs[1], 0x0E) * 0x80
		if bit32.btest(ExRegs[0], 0x40) then
			Cart.SelectChrPage(Slot, bit32.bor(OuterBank, bit32.band(Page, 0x7F), bit32.band(ExRegs[1], 0x20) * 0x04), ChrType)
		else
			Cart.SelectChrPage(Slot, bit32.bor(OuterBank, Page), ChrType)
		end
	end

	-- MesenCE drops the memory type here
	function Core.SelectPrgPage(Slot: number, Page: number, _MemoryType: number?)
		local SBank = 0
		local Bank = 0
		local Mask: number

		if bit32.btest(ExRegs[0], 0x40) then
			Mask = 0x0F
			SBank = bit32.band(ExRegs[1], 0x10)
			if bit32.btest(ExRegs[0], 0x80) then
				Bank = bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x10, bit32.band(ExRegs[1], 0x08) * 0x08, bit32.band(ExRegs[0], 0x07), bit32.rshift(SBank, 1))
			end
		else
			Mask = 0x1F
			if bit32.btest(ExRegs[0], 0x80) then
				Bank = bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x10, bit32.band(ExRegs[1], 0x08) * 0x08, bit32.band(ExRegs[0], 0x0F))
			end
		end

		if bit32.btest(ExRegs[0], 0x80) then
			Bank *= 2
			if bit32.btest(ExRegs[0], 0x20) then
				Bank = bit32.band(Bank, 0xFC)
				Cart.SelectPrgPage(0, Bank)
				Cart.SelectPrgPage(1, Bank + 1)
				Cart.SelectPrgPage(2, Bank + 2)
				Cart.SelectPrgPage(3, Bank + 3)
			else
				Cart.SelectPrgPage(0, Bank)
				Cart.SelectPrgPage(1, Bank + 1)
				Cart.SelectPrgPage(2, Bank)
				Cart.SelectPrgPage(3, Bank + 1)
			end
		else
			Cart.SelectPrgPage(Slot, bit32.bor(bit32.band(ExRegs[1], 0x03) * 0x20, bit32.band(ExRegs[1], 0x08) * 0x10, bit32.band(Page, Mask), SBank))
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Mapper215.Configure,
	Create = Create,
}
