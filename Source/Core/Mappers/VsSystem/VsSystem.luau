--!optimize 2

--[[
	Mapper 99 (VS. System), a port of MesenCE's VsSystem: 32 KB of PRG and 8 KB of CHR per console, with
	bit 2 of the $4016 write (the VS control manager's PRG/CHR select bit) switching the CHR bank (and the
	first 8 KB PRG bank of 40 KB images). A DualSystem image holds both consoles' banks: the sub console
	uses the second half (or, for unpadded 48 KB images, PRG banks 3-5).

	Without an NES 2.0 header the mapper sees a VS. System, a DualSystem when the PRG is 64 KB or more
	(Config.System and Config.VsType; the console still uses the loader's values, as MesenCE does).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- VsSystemType
const VsDefault = 0
const VsDualSystem = 5
const VsRaidOnBungelingBay = 6

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
		WorkRamSize = 0x800,
		System = if Info.IsNes20 then nil else "VsSystem",
		VsType = if Info.IsNes20 then nil elseif buffer.len(Info.Prg) >= 0x10000 then VsDualSystem else VsDefault,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const VsType = Cart.VsType
	const PrgSize = Cart.PrgSize
	const IsSub = Cart.IsVsSubConsole
	const ChrOuter = if IsSub then 2 else 0
	const GetPrgChrSelectBit = Cart.GetVsPrgChrSelectBit

	local PrgChrSelectBit = 0

	const function Init()
		local Initialized = false
		if PrgSize == 0xC000 then
			-- 48 KB: an unpadded DualSystem image
			if VsType == VsDualSystem then
				const PrgOuter = if IsSub then 3 else 0
				Cart.SelectPrgPage(1, 0 + PrgOuter)
				Cart.SelectPrgPage(2, 1 + PrgOuter)
				Cart.SelectPrgPage(3, 2 + PrgOuter)
				Initialized = true
			elseif VsType == VsRaidOnBungelingBay then
				if IsSub then
					Cart.SelectPrgPage(0, 4)
				else
					for Slot = 0, 3 do
						Cart.SelectPrgPage(Slot, Slot)
					end
				end
				Initialized = true
			end
		end

		if not Initialized then
			const PrgOuter = if IsSub then 4 else 0
			for Slot = 0, 3 do
				Cart.SelectPrgPage(Slot, bit32.bor(Slot, PrgOuter))
			end
		end

		Cart.SelectChrPage(0, ChrOuter)
	end

	const function CpuClock()
		const Bit = GetPrgChrSelectBit()
		if PrgChrSelectBit ~= Bit then
			PrgChrSelectBit = Bit
			-- The PPU renders this cycle's start with the old CHR bank
			Cart.SyncPpu()
			if VsType == VsDefault and PrgSize > 0x8000 then
				-- 40 KB images (VS. Gumshoe): the bit also switches $8000-$9FFF
				Cart.SelectPrgPage(0, Bit * 4)
			end
			Cart.SelectChrPage(0, bit32.bor(Bit, ChrOuter))
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgChrSelectBit)
	end

	const function Deserialize(Read: () -> number)
		PrgChrSelectBit = Read()
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
