--!optimize 2
--!native

--[[
	Mappers 16, 153, 157 and 159 (Bandai FCG-1/2 and LZ93D50), a port of MesenCE's BandaiFcg: 16 KB PRG
	and 1 KB CHR banking, a 16-bit CPU-cycle IRQ counter and the serial EEPROMs (24C01/24C02) read at
	$6000-$7FFF. Mapper 153 banks 512 KB PRG with the CHR registers and has plain work RAM instead.

	Design Notes
		The Datach barcode reader (mapper 157) gets no input: with no barcode its output is always 0.
		The battery is the standard EEPROM, then the extra one, then (without the extra EEPROM) the default
		battery; MesenCE keeps each EEPROM in its own file and skips the save RAM file with the extra EEPROM.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const BaseEeprom24C0X = require("./BaseEeprom24C0X")
const NewEeprom24C01 = require("./Eeprom24C01")
const NewEeprom24C02 = require("./Eeprom24C02")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x400,
		RegisterStart = 0x6000,
		RegisterEnd = 0xFFFF,
		AllowRegisterRead = true,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Info = Cart.Info
	const MapperId = Info.MapperId
	const SubMapperId = Info.SubMapperId
	-- The FCG-1/2 (mapper 16 submapper 4) writes the counter directly; the LZ93D50 latches a reload value
	const IsFcg = MapperId == 16 and SubMapperId == 4
	const ChrRegs = buffer.create(8)

	local IrqEnabled = false
	local IrqCounter = 0
	local IrqReload = 0
	local PrgPage = 0
	local PrgBankSelect = 0
	local StandardEeprom: BaseEeprom24C0X.Eeprom? = nil
	local ExtraEeprom: BaseEeprom24C0X.Eeprom? = nil

	const function CpuClock()
		if IrqEnabled then
			-- The counter is checked before decrementing
			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
			end
			IrqCounter = (IrqCounter - 1) % 0x10000
		end
	end

	const function ReadRegister(_Address: number): number
		local Output = 0
		if const Standard = StandardEeprom then
			if const Extra = ExtraEeprom then
				Output = if Standard.Read() ~= 0 and Extra.Read() ~= 0 then 0x10 else 0
			else
				Output = Standard.Read() * 0x10
			end
		end
		return bit32.bor(Output, bit32.band(Cart.GetOpenBus(), 0xE7))
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = Address % 0x10
		if Register <= 0x07 then
			buffer.writeu8(ChrRegs, Register, Value)
			if MapperId == 153 or Cart.GetPrgPageCount() >= 0x20 then
				PrgBankSelect = 0
				for Index = 0, 7 do
					PrgBankSelect = bit32.bor(PrgBankSelect, (buffer.readu8(ChrRegs, Index) % 0x2) * 0x10)
				end
				Cart.SelectPrgPage(0, bit32.bor(PrgPage, PrgBankSelect))
				Cart.SelectPrgPage(1, bit32.bor(0x0F, PrgBankSelect))
			elseif not Cart.HasChrRam() and MapperId ~= 157 then
				Cart.SelectChrPage(Register, Value)
			end

			if ExtraEeprom and MapperId == 157 and Register <= 3 then
				ExtraEeprom.WriteScl(bit32.rshift(Value, 3) % 0x2)
			end
		elseif Register == 0x08 then
			PrgPage = Value % 0x10
			Cart.SelectPrgPage(0, bit32.bor(PrgPage, PrgBankSelect))
		elseif Register == 0x09 then
			const Mirroring = Value % 0x4
			if Mirroring == 0 then
				Cart.SetMirroringType(Cartridge.Vertical)
			elseif Mirroring == 1 then
				Cart.SetMirroringType(Cartridge.Horizontal)
			elseif Mirroring == 2 then
				Cart.SetMirroringType(Cartridge.ScreenAOnly)
			else
				Cart.SetMirroringType(Cartridge.ScreenBOnly)
			end
		elseif Register == 0x0A then
			IrqEnabled = bit32.btest(Value, 0x01)
			-- The LZ93D50 copies the latch to the counter (MesenCE also needs this for Famicom Jump II)
			if not IsFcg then
				IrqCounter = IrqReload
			end
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0x0B then
			if not IsFcg then
				IrqReload = bit32.band(IrqReload, 0xFF00) + Value
			else
				IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
			end
		elseif Register == 0x0C then
			if not IsFcg then
				IrqReload = IrqReload % 0x100 + Value * 0x100
			else
				IrqCounter = IrqCounter % 0x100 + Value * 0x100
			end
		elseif Register == 0x0D then
			if MapperId == 153 then
				Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, if Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam, if bit32.btest(Value, 0x20) then Cartridge.ReadWrite else Cartridge.NoAccess)
			else
				const Scl = bit32.rshift(Value, 5) % 0x2
				const Sda = bit32.rshift(Value, 6) % 0x2
				if StandardEeprom then
					StandardEeprom.Write(Scl, Sda)
				end
				if ExtraEeprom then
					ExtraEeprom.WriteSda(Sda)
				end
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 7 do
			Write(buffer.readu8(ChrRegs, Index))
		end
		Write(if IrqEnabled then 1 else 0)
		Write(IrqCounter)
		Write(IrqReload)
		Write(PrgPage)
		Write(PrgBankSelect)
		if StandardEeprom then
			StandardEeprom.Serialize(Write)
		end
		if ExtraEeprom then
			ExtraEeprom.Serialize(Write)
		end
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 7 do
			buffer.writeu8(ChrRegs, Index, Read())
		end
		IrqEnabled = Read() ~= 0
		IrqCounter = Read()
		IrqReload = Read()
		PrgPage = Read()
		PrgBankSelect = Read()
		if StandardEeprom then
			StandardEeprom.Deserialize(Read)
		end
		if ExtraEeprom then
			ExtraEeprom.Deserialize(Read)
		end
	end

	-- InitMapper: only $6000-$7FFF reads are registers
	Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterRead)

	if MapperId == 157 then
		-- Datach: a 24C02 shared by all games, plus a 24C01 on the cartridge (Battle Rush; NES 2.0 headers
		-- denote it with 128 bytes of PRG-NVRAM)
		if not Info.IsNes20 or Info.HeaderSaveRamSize == 128 then
			ExtraEeprom = NewEeprom24C01()
		end
		StandardEeprom = NewEeprom24C02()
	elseif MapperId == 159 then
		StandardEeprom = NewEeprom24C01()
	elseif MapperId == 16 then
		-- Submapper 4 (FCG-1/2) has no EEPROM; submapper 5 (LZ93D50) has none or a 24C02
		if SubMapperId == 0 or (SubMapperId == 5 and Cart.SaveRamSize == 256) then
			StandardEeprom = NewEeprom24C02()
		end
	end

	if MapperId ~= 16 then
		-- Mappers 153, 157 and 159 mirror the ports only across $8000-$FFFF; 153 has RAM at $6000-$7FFF
		if MapperId == 153 then
			Cart.RemoveRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterAny)
		else
			Cart.RemoveRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterWrite)
		end
	elseif SubMapperId == 4 then
		Cart.RemoveRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)
	elseif SubMapperId == 5 then
		Cart.RemoveRegisterRange(0x6000, 0x7FFF, Cartridge.RegisterWrite)
	end

	-- Last bank
	Cart.SelectPrgPage(1, 0x0F)

	const BatteryRegions: { Cartridge.BatteryRegion } = {}

	if StandardEeprom then
		table.insert(BatteryRegions, { Source = StandardEeprom.State.RomData, Base = 0, Size = StandardEeprom.State.Capacity })
	end

	if ExtraEeprom then
		table.insert(BatteryRegions, { Source = ExtraEeprom.State.RomData, Base = 0, Size = ExtraEeprom.State.Capacity })
	else
		table.move(Cart.DefaultBatteryRegions, 1, #Cart.DefaultBatteryRegions, #BatteryRegions + 1, BatteryRegions)
	end

	return {
		CpuClock = CpuClock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		BatteryRegions = BatteryRegions,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
