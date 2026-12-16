--!optimize 2

--[[
	Mapper 80 (Taito X1-005), a port of MesenCE's TaitoX1005: registers at $7EF0-$7EFF for 8 KB PRG, 2 KB
	and 1 KB CHR banks and mirroring, and 128 bytes of RAM at $7F00-$7FFF (mirrored once) enabled by
	writing $A3. With alternate mirroring (mapper 207) the CHR registers' bit 7 selects the nametables.
	New builds the mapper; Create is mapper 80.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		RegisterStart = 0x7EF0,
		RegisterEnd = 0x7EFF,
		WorkRamSize = 0x100,
		WorkRamPageSize = 0x100,
		SaveRamSize = 0x100,
		SaveRamPageSize = 0x100,
		ForceSaveRamSize = Info.HasBattery,
		ForceWorkRamSize = not Info.HasBattery,
	}
end

const function New(Cart: Cartridge.Cart, AlternateMirroring: boolean): Cartridge.Hooks
	const RamType = if Cart.Info.HasBattery then Cartridge.SaveRam else Cartridge.WorkRam

	local RamPermission = 0

	const function UpdateRamAccess()
		Cart.SetCpuMemoryMapping(0x7F00, 0x7FFF, 0, RamType, if RamPermission == 0xA3 then Cartridge.ReadWrite else Cartridge.NoAccess)
	end

	-- The 128 bytes of RAM are mirrored once: writes to $7F00-$7FFF also go to the other half
	const function WriteRam(Address: number, Value: number)
		if bit32.band(Address, 0xFF00) == 0x7F00 then
			Cart.InternalWriteRam(bit32.bxor(Address, 0x80), Value)
		end
		Cart.InternalWriteRam(Address, Value)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x7EF0 then
			Cart.SelectChrPage(0, Value)
			Cart.SelectChrPage(1, Value + 1)
			if AlternateMirroring then
				Cart.SetNametable(0, bit32.rshift(Value, 7))
				Cart.SetNametable(1, bit32.rshift(Value, 7))
			end
		elseif Address == 0x7EF1 then
			Cart.SelectChrPage(2, Value)
			Cart.SelectChrPage(3, Value + 1)
			if AlternateMirroring then
				Cart.SetNametable(2, bit32.rshift(Value, 7))
				Cart.SetNametable(3, bit32.rshift(Value, 7))
			end
		elseif Address <= 0x7EF5 then
			Cart.SelectChrPage(Address - 0x7EF2 + 4, Value)
		elseif Address <= 0x7EF7 then
			if not AlternateMirroring then
				Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Vertical else Cartridge.Horizontal)
			end
		elseif Address <= 0x7EF9 then
			RamPermission = Value
			UpdateRamAccess()
		elseif Address <= 0x7EFB then
			Cart.SelectPrgPage(0, Value)
		elseif Address <= 0x7EFD then
			Cart.SelectPrgPage(1, Value)
		else
			Cart.SelectPrgPage(2, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(RamPermission)
	end

	const function Deserialize(Read: () -> number)
		RamPermission = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(3, -1)
	UpdateRamAccess()

	return {
		WriteRam = WriteRam,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return New(Cart, false)
end

return {
	Configure = Configure,
	Create = Create,
	New = New,
}
