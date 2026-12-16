--!optimize 2

--[[
	Mapper 112 (NTDEC/Asder), a port of MesenCE's Mapper112: an MMC3-like register select/data pair for two
	8 KB PRG banks, two 2 KB and four 1 KB CHR banks, an outer CHR bank register and mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		RegisterStart = 0x8000,
		RegisterEnd = 0xFFFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- Registers 0-7 at indices 1-8
	const Registers: { number } = table.create(8, 0)

	local CurrentRegister = 0
	local OuterChrBank = 0

	const function UpdateState()
		Cart.SelectPrgPage(0, Registers[1])
		Cart.SelectPrgPage(1, Registers[2])

		Cart.SelectChrPage2x(0, Registers[3])
		Cart.SelectChrPage2x(1, Registers[4])
		Cart.SelectChrPage(4, bit32.bor(Registers[5], bit32.band(OuterChrBank, 0x10) * 0x10))
		Cart.SelectChrPage(5, bit32.bor(Registers[6], bit32.band(OuterChrBank, 0x20) * 0x08))
		Cart.SelectChrPage(6, bit32.bor(Registers[7], bit32.band(OuterChrBank, 0x40) * 0x04))
		Cart.SelectChrPage(7, bit32.bor(Registers[8], bit32.band(OuterChrBank, 0x80) * 0x02))
	end

	const function Init()
		CurrentRegister = 0
		OuterChrBank = 0
		for Index = 1, 8 do
			Registers[Index] = 0
		end

		Cart.SetMirroringType(Cartridge.Vertical)
		Cart.AddRegisterRange(0x4020, 0x5FFF, Cartridge.RegisterWrite)

		Cart.SelectPrgPage(2, -2)
		Cart.SelectPrgPage(3, -1)
		UpdateState()
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8000 then
			CurrentRegister = Value % 0x8
		elseif Register == 0xA000 then
			Registers[CurrentRegister + 1] = Value
		elseif Register == 0xC000 then
			OuterChrBank = Value
		elseif Register == 0xE000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		end

		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, 8 do
			Write(Registers[Index])
		end
		Write(CurrentRegister)
		Write(OuterChrBank)
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 8 do
			Registers[Index] = Read()
		end
		CurrentRegister = Read()
		OuterChrBank = Read()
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
