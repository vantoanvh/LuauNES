--!optimize 2

--[[
	Mapper 164 (Waixing), a port of MesenCE's Waixing164: $5000 and $5100 write the low and high nibbles
	of the 32 KB PRG bank.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgBank = 0

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0x7300)
		if Register == 0x5000 then
			PrgBank = bit32.band(PrgBank, 0xF0) + Value % 0x10
			Cart.SelectPrgPage(0, PrgBank)
		elseif Register == 0x5100 then
			PrgBank = PrgBank % 0x10 + Value % 0x10 * 16
			Cart.SelectPrgPage(0, PrgBank)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgBank)
	end

	const function Deserialize(Read: () -> number)
		PrgBank = Read()
	end

	-- InitMapper
	PrgBank = 0x0F
	Cart.SelectPrgPage(0, PrgBank)
	Cart.SelectChrPage(0, 0)

	return {
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
