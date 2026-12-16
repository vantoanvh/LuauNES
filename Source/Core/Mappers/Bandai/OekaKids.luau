--!optimize 2
--!native

--[[
	Mapper 96 (Bandai Oeka Kids), a port of MesenCE's OekaKids: 32 KB PRG banking, and the lower 4 KB CHR
	bank latched from nametable address bits 8-9 when the PPU bus enters $2000-$2FFF.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		HasBusConflicts = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local OuterChrBank = 0
	local InnerChrBank = 0
	local LastAddress = 0

	const function UpdateChrBanks()
		Cart.SelectChrPage(0, OuterChrBank + InnerChrBank)
		Cart.SelectChrPage(1, OuterChrBank + 0x03)
	end

	const function VramAddressChange(Address: number)
		if bit32.band(LastAddress, 0x3000) ~= 0x2000 and bit32.band(Address, 0x3000) == 0x2000 then
			InnerChrBank = bit32.rshift(Address, 8) % 0x4
			UpdateChrBanks()
		end
		LastAddress = Address
	end

	const function WriteRegister(_Address: number, Value: number)
		Cart.SelectPrgPage(0, Value % 0x4)
		OuterChrBank = bit32.band(Value, 0x04)
		UpdateChrBanks()
	end

	-- CHR latching only: no IRQ
	const function GetDotsUntilIrq(): number
		return math.huge
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(OuterChrBank)
		Write(InnerChrBank)
		Write(LastAddress)
	end

	const function Deserialize(Read: () -> number)
		OuterChrBank = Read()
		InnerChrBank = Read()
		LastAddress = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(0, 0)

	return {
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
