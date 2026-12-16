--!optimize 2

--[[
	Mapper 173 (TXC 01-22211 with CHR enable), a port of MesenCE's Txc22211C (a Txc22211A subclass):
	fixed PRG; the chip's Y flag enables CHR (small CHR ROM) or forms CHR bank bit 1.
]]

const Cartridge = require("@Core/Cartridge")
const NewTxcChip = require("./TxcChip")
const Txc22211A = require("./Txc22211A")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function UpdateBanks(Txc: NewTxcChip.TxcChip)
		Cart.SelectPrgPage(0, 0)
		if Cart.ChrRomSize > 0x2000 then
			Cart.SelectChrPage(0, bit32.band(Txc.GetOutput(), 0x01) + (if Txc.GetY() then 0x02 else 0) + bit32.band(Txc.GetOutput(), 0x02) * 2)
		elseif Txc.GetY() then
			Cart.SelectChrPage(0, 0)
		else
			Cart.RemovePpuMemoryMapping(0, 0x1FFF)
		end
	end

	return Txc22211A.CreateWith(Cart, UpdateBanks)
end

return {
	Configure = Txc22211A.Configure,
	Create = Create,
}
