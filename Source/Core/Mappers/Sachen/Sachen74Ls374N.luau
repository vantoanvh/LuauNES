--!optimize 2

--[[
	Mappers 150 and 243 (Sachen 74LS374N), a port of MesenCE's Sachen74LS374N: an indexed register file
	at $4100/$4101 (mask $C101) selects the 32 KB PRG bank, the 8 KB CHR bank and the mirroring. Mapper
	150 has a DIP switch that ORs writes with $04 and makes D2 open bus on reads.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4100,
		RegisterEnd = 0x7FFF,
		AllowRegisterRead = true,
		DipSwitchCount = if Info.MapperId == 150 then 1 else 0,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsMapper150 = Cart.Info.MapperId == 150
	const Regs: { number } = table.create(8, 0)
	Regs[0] = 0

	local CurrentRegister = 0

	const function UpdateState()
		local ChrPage: number
		if IsMapper150 then
			ChrPage = bit32.band(Regs[4], 0x01) * 4 + bit32.band(Regs[6], 0x03)
		else
			ChrPage = bit32.band(Regs[2], 0x01) + bit32.band(Regs[4], 0x01) * 2 + bit32.band(Regs[6], 0x03) * 4
		end
		Cart.SelectChrPage(0, ChrPage)
		Cart.SelectPrgPage(0, bit32.band(Regs[5], 0x03))

		const Mirroring = bit32.rshift(Regs[7], 1) % 0x4
		if Mirroring == 0 then
			Cart.SetNametables(0, 0, 0, 1)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.Horizontal)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.Vertical)
		else
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		end
	end

	const function ReadRegister(Address: number): number
		const OpenBus = Cart.GetOpenBus()
		if bit32.band(Address, 0xC101) == 0x4101 then
			if bit32.btest(Cart.GetDipSwitches(), 0x01) then
				return bit32.bor(bit32.band(OpenBus, 0xFC), bit32.band(Regs[CurrentRegister], 0x03))
			end
			return bit32.bor(bit32.band(OpenBus, 0xF8), bit32.band(Regs[CurrentRegister], 0x07))
		end
		return OpenBus
	end

	const function WriteRegister(Address: number, Value: number)
		local Data = Value
		if bit32.btest(Cart.GetDipSwitches(), 0x01) then
			Data = bit32.bor(Data, 0x04)
		end

		const Register = bit32.band(Address, 0xC101)
		if Register == 0x4100 then
			CurrentRegister = bit32.band(Data, 0x07)
		elseif Register == 0x4101 then
			Regs[CurrentRegister] = bit32.band(Data, 0x07)
			UpdateState()
		end
	end

	-- Registers cover $4100-$7FFF
	const function IsReadPlain(Address: number): boolean
		return Address >= 0x8000
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(Regs[Index])
		end
		Write(CurrentRegister)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			Regs[Index] = Read()
		end
		CurrentRegister = Read()
	end

	-- InitMapper
	UpdateState()

	return {
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		IsReadPlain = IsReadPlain,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
