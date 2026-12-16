--!optimize 2

--[[
	Mapper 218 (Magic Floor), a port of MesenCE's MagicFloor218: no CHR memory, the pattern tables come from
	the nametable RAM, wired by the header's mirroring (one PPU address line picks the 1 KB nametable).

	Design Notes
		MesenCE reads bit 0 of the raw iNES header byte 6 to pick screen A or B when the header asks for four
		screens. RomInfo does not carry the raw header, so that bit is taken as 0 (screen A) until it does.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- Bit 0 of the raw header byte 6
	const HeaderMirroringBit = Cart.Info.HeaderByte6 % 2

	const function Init()
		Cart.SelectPrgPage(0, 0)

		if Cart.GetMirroringType() == Cartridge.FourScreens then
			Cart.SetMirroringType(if HeaderMirroringBit ~= 0 then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
		end

		-- Screen B's mask selects no pattern address: every 1 KB pattern slot maps nametable 0 (as MesenCE)
		const Mirroring = Cart.GetMirroringType()
		local Mask = 0
		if Mirroring == Cartridge.Vertical then
			Mask = 0x400
		elseif Mirroring == Cartridge.Horizontal then
			Mask = 0x800
		elseif Mirroring == Cartridge.ScreenAOnly then
			Mask = 0x1000
		elseif Mirroring == Cartridge.ScreenBOnly then
			Mask = 0x2000
		end

		for Index = 0, 7 do
			const Address = Index * 0x400
			Cart.SetPpuMemoryMapping(Address, Address + 0x3FF, if bit32.btest(Address, Mask) then 1 else 0, Cartridge.NametableRam)
		end
	end

	return {
		Init = Init,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
