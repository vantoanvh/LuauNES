--!optimize 2
--!native

--[[
	Mapper 156 (Daou Infosys), a port of MesenCE's DaouInfosys: eight 1 KB CHR banks with separate
	low/high byte registers, a 16 KB PRG bank and mirroring at $C000-$C014.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x400,
		RegisterStart = 0xC000,
		RegisterEnd = 0xC014,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const ChrLow: { number } = table.create(8, 0)
	ChrLow[0] = 0
	const ChrHigh: { number } = table.create(8, 0)
	ChrHigh[0] = 0

	const function UpdateChrBanks()
		for Index = 0, 7 do
			Cart.SelectChrPage(Index, ChrHigh[Index] * 0x100 + ChrLow[Index])
		end
	end

	const function Init()
		for Index = 0, 7 do
			ChrLow[Index] = 0
			ChrHigh[Index] = 0
		end
		Cart.SelectPrgPage(1, -1)
		Cart.SetMirroringType(Cartridge.ScreenAOnly)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0xC00F then
			const Bank = Address % 0x4 + (if Address >= 0xC008 then 4 else 0)
			if bit32.btest(Address, 0x04) then
				ChrHigh[Bank] = Value
			else
				ChrLow[Bank] = Value
			end
			UpdateChrBanks()
		elseif Address == 0xC010 then
			Cart.SelectPrgPage(0, Value)
		elseif Address == 0xC014 then
			Cart.SetMirroringType(if Value % 0x2 == 1 then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(ChrLow[Index])
		end
		for Index = 0, 7 do
			Write(ChrHigh[Index])
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			ChrLow[Index] = Read()
		end
		for Index = 0, 7 do
			ChrHigh[Index] = Read()
		end
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
