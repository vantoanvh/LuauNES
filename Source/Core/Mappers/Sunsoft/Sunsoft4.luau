--!optimize 2
--!native

--[[
	Mapper 68 (Sunsoft-4), a port of MesenCE's Sunsoft4: 16 KB PRG and 2 KB CHR banking, CHR ROM as
	nametables, work RAM enable and the Nantettatte!! Baseball external ROM, which stays mapped while the
	licensing timer (reloaded by writes to $6000-$7FFF) runs.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

-- CPU cycles the external ROM stays enabled after a write to $6000-$7FFF
const LicensingTimerCycles = 1024 * 105

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x800,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const RamType = if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam

	local NametableReg0 = 0
	local NametableReg1 = 0
	local UseChrForNametables = false
	local PrgRamEnabled = false
	local LicensingTimer = 0
	local UsingExternalRom = false
	local ExternalPage = 0

	const function UpdateNametables()
		if UseChrForNametables then
			const Mirroring = Cart.GetMirroringType()
			const Access = if Cart.ChrRamSize > 0 then Cartridge.ReadWrite else Cartridge.Read
			for Index = 0, 3 do
				-- Four-screen mirroring is not supported by this mapper (register 0)
				local Register = 0
				if Mirroring == Cartridge.Vertical then
					Register = Index % 0x2
				elseif Mirroring == Cartridge.Horizontal then
					Register = Index // 2
				elseif Mirroring == Cartridge.ScreenBOnly then
					Register = 1
				end

				const StartAddress = 0x2000 + Index * 0x400
				const Page = if Register == 0 then NametableReg0 else NametableReg1
				Cart.SetPpuMemoryMappingOffset(StartAddress, StartAddress + 0x3FF, Cartridge.ChrDefault, Page * 0x400, Access)
			end
		else
			-- Back to the regular nametables
			Cart.SetMirroringType(Cart.GetMirroringType())
		end
	end

	const function UpdateState()
		Cart.SetCpuMemoryMapping(0x6000, 0x7FFF, 0, RamType, if PrgRamEnabled then Cartridge.ReadWrite else Cartridge.NoAccess)

		if UsingExternalRom then
			if LicensingTimer == 0 then
				Cart.RemoveCpuMemoryMapping(0x8000, 0xBFFF)
			else
				Cart.SelectPrgPage(0, ExternalPage)
			end
		end
	end

	const function CpuClock()
		if LicensingTimer ~= 0 then
			LicensingTimer -= 1
			if LicensingTimer == 0 then
				UpdateState()
			end
		end
	end

	const function WriteRam(Address: number, Value: number)
		if Address >= 0x6000 and Address <= 0x7FFF then
			LicensingTimer = LicensingTimerCycles
			UpdateState()
		end
		Cart.InternalWriteRam(Address, Value)
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF000)
		if Register == 0x8000 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0x9000 then
			Cart.SelectChrPage(1, Value)
		elseif Register == 0xA000 then
			Cart.SelectChrPage(2, Value)
		elseif Register == 0xB000 then
			Cart.SelectChrPage(3, Value)
		elseif Register == 0xC000 then
			NametableReg0 = bit32.bor(Value, 0x80)
			UpdateNametables()
		elseif Register == 0xD000 then
			NametableReg1 = bit32.bor(Value, 0x80)
			UpdateNametables()
		elseif Register == 0xE000 then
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
			UseChrForNametables = bit32.btest(Value, 0x10)
			UpdateNametables()
		elseif Register == 0xF000 then
			const PageCount = Cart.GetPrgPageCount()
			if not bit32.btest(Value, 0x08) and PageCount > 8 then
				UsingExternalRom = true
				ExternalPage = bit32.bor(0x08, Value % 0x8 % (PageCount - 0x08))
				Cart.SelectPrgPage(0, ExternalPage)
			else
				UsingExternalRom = false
				Cart.SelectPrgPage(0, Value % 0x8)
			end

			PrgRamEnabled = bit32.btest(Value, 0x10)
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(NametableReg0)
		Write(NametableReg1)
		Write(if UseChrForNametables then 1 else 0)
		Write(if PrgRamEnabled then 1 else 0)
		Write(if UsingExternalRom then 1 else 0)
		Write(ExternalPage)
		Write(LicensingTimer)
	end

	const function Deserialize(Read: () -> number)
		NametableReg0 = Read()
		NametableReg1 = Read()
		UseChrForNametables = Read() ~= 0
		PrgRamEnabled = Read() ~= 0
		UsingExternalRom = Read() ~= 0
		ExternalPage = Read()
		LicensingTimer = Read()
	end

	-- InitMapper: bank 0 is undefined at power on, some games expect the first page
	Cart.SelectPrgPage(0, 0)
	Cart.SelectPrgPage(1, 7)
	UpdateState()

	return {
		CpuClock = CpuClock,
		WriteRam = WriteRam,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
