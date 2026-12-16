--!optimize 2
--!native

--[[
	Mapper 216 (Bonza), a port of MesenCE's Mapper216: address bit 0 selects the 32 KB PRG bank, bits 1-3
	the 8 KB CHR bank; $5000 reads 0 and also latches the banks when written.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const function WriteRegister(Address: number, _Value: number)
		Cart.SelectPrgPage(0, Address % 0x2)
		Cart.SelectChrPage(0, bit32.rshift(bit32.band(Address, 0x0E), 1))
	end

	-- $5000 (for Videopoker Bonza?)
	const function ReadRegister(_Address: number): number
		return 0
	end

	-- The only register read is $5000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const function Init()
		WriteRegister(0x8000, 0)
		Cart.AddRegisterRange(0x5000, 0x5000)
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
