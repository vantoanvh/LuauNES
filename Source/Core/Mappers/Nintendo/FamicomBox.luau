--!optimize 2
--!native

--[[
	UNIF SSS-NROM-256 (FamicomBox menu board), a port of MesenCE's FamicomBox: NROM-256 with 8 KB of
	internal RAM and the $5000-$5007 system registers (exception, DIP switch and status reads; writes are
	not implemented, as in MesenCE).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
		AllowRegisterRead = true,
		InternalRamSize = 0x2000,
		DipSwitchCount = 8,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Registers: { number } = table.create(8, 0)
	Registers[0] = 0

	const function Init()
		Registers[7] = 0xFF
		Cart.SelectPrgPage(0, 0)
		Cart.SelectPrgPage(1, 1)
		Cart.SelectChrPage(0, 0)
	end

	const function Reset(_SoftReset: boolean)
		for Index = 0, 5 do
			Registers[Index] = 0
		end
	end

	const function ReadRegister(Address: number): number
		const Register = Address % 0x8
		if Register == 0 then
			-- Exception source: clear all exceptions
			Registers[0] = 0xFF
			return Registers[0]
		elseif Register == 2 then
			return Cart.GetDipSwitches()
		elseif Register == 7 then
			-- TV type: game, key not turned, relay B
			return 0x22
		end
		return 0
	end

	-- Registers sit at $5000-$5FFF: reads from $6000 up are plain
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(Registers[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			Registers[Index] = Read()
		end
	end

	return {
		Init = Init,
		Reset = Reset,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
