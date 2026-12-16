--!optimize 2
--!native

--[[
	Mapper 60 (reset-based 4-in-1), a port of MesenCE's Mapper60: each soft reset selects the next of four
	games (mirrored 16 KB PRG bank and 8 KB CHR bank); there are no writable registers.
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
	local ResetCounter = 0

	const function Init()
		ResetCounter = 0
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 0)
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(SoftReset: boolean)
		if SoftReset then
			ResetCounter = (ResetCounter + 1) % 4

			Cart.SelectPrgPage(0, ResetCounter)
			Cart.SelectPrgPage(1, ResetCounter)
			Cart.SelectChrPage(0, ResetCounter)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(ResetCounter)
	end

	const function Deserialize(Read: () -> number)
		ResetCounter = Read()
	end

	return {
		Init = Init,
		Reset = Reset,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
