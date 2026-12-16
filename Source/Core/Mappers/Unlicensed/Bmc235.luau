--!optimize 2
--!native

--[[
	Mapper 235 (Golden Game multicarts), a port of MesenCE's Bmc235: PRG bank, PRG mode and mirroring
	decoded from the write address; chip selects beyond the ROM size unmap PRG (open bus).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- MesenCE's config[mode][chip]: outer bank bits and whether the chip is absent (open bus), indexed
-- mode * 4 + chip + 1, mode from the PRG size (1/2/4/other MB)
const ChipBank = { 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x20, 0x00, 0x00, 0x00, 0x20, 0x40, 0x00, 0x20, 0x40, 0x60 }
const ChipOpenBus = { false, true, true, true, false, true, false, true, false, true, false, false, false, false, false, false }

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local OpenBus = false

	const function Init()
		Cart.SelectPrgPage2x(0, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		Cart.SelectPrgPage2x(0, 0)
		OpenBus = false
	end

	const function WriteRegister(Address: number, Value: number)
		if bit32.btest(Address, 0x0400) then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		else
			Cart.SetMirroringType(if bit32.btest(Address, 0x2000) then Cartridge.Horizontal else Cartridge.Vertical)
		end

		const PageCount = Cart.GetPrgPageCount()
		const Mode = if PageCount == 64 then 0 elseif PageCount == 128 then 1 elseif PageCount == 256 then 2 else 3
		const ConfigIndex = Mode * 4 + bit32.rshift(Address, 8) % 0x4 + 1

		local Bank = ChipBank[ConfigIndex] + Address % 0x20

		OpenBus = false
		if ChipOpenBus[ConfigIndex] then
			OpenBus = true
			Cart.RemoveCpuMemoryMapping(0x8000, 0xFFFF)
		elseif bit32.btest(Address, 0x800) then
			Bank = Bank * 2 + bit32.rshift(Address, 12) % 0x2
			Cart.SelectPrgPage(0, Bank)
			Cart.SelectPrgPage(1, Bank)
		else
			Cart.SelectPrgPage2x(0, Bank * 2)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if OpenBus then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		OpenBus = Read() ~= 0
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
