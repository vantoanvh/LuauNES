--!optimize 2

--[[
	Mappers 82 and 552 (Taito X1-017), a port of MesenCE's TaitoX1017: registers at $7EF0-$7EFF for 8 KB
	PRG banks (bit-reversed on mapper 552), two CHR layouts and 5 KB of save RAM at $6000-$73FF in three
	write-protected areas.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
		RegisterStart = 0x7EF0,
		RegisterEnd = 0x7EFF,
		SaveRamSize = 0x1400,
		SaveRamPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const IsMapper82 = Cart.Info.MapperId == 82
	const ChrRegs = buffer.create(6)
	const RamPermission = buffer.create(3)

	local ChrMode = 0

	const function UpdateRamAccess()
		const FirstAccess = if buffer.readu8(RamPermission, 0) == 0xCA then Cartridge.ReadWrite else Cartridge.NoAccess
		const SecondAccess = if buffer.readu8(RamPermission, 1) == 0x69 then Cartridge.ReadWrite else Cartridge.NoAccess
		const ThirdAccess = if buffer.readu8(RamPermission, 2) == 0x84 then Cartridge.ReadWrite else Cartridge.NoAccess
		Cart.SetCpuMemoryMapping(0x6000, 0x63FF, 0, Cartridge.SaveRam, FirstAccess)
		Cart.SetCpuMemoryMapping(0x6400, 0x67FF, 1, Cartridge.SaveRam, FirstAccess)
		Cart.SetCpuMemoryMapping(0x6800, 0x6BFF, 2, Cartridge.SaveRam, SecondAccess)
		Cart.SetCpuMemoryMapping(0x6C00, 0x6FFF, 3, Cartridge.SaveRam, SecondAccess)
		Cart.SetCpuMemoryMapping(0x7000, 0x73FF, 4, Cartridge.SaveRam, ThirdAccess)
	end

	-- Registers 0 and 1 (2 KB banks) ignore their low bit
	const function UpdateChrBanking()
		const Bank0 = bit32.band(buffer.readu8(ChrRegs, 0), 0xFE)
		const Bank1 = bit32.band(buffer.readu8(ChrRegs, 1), 0xFE)
		if ChrMode == 0 then
			Cart.SelectChrPage2x(0, Bank0)
			Cart.SelectChrPage2x(1, Bank1)
			Cart.SelectChrPage(4, buffer.readu8(ChrRegs, 2))
			Cart.SelectChrPage(5, buffer.readu8(ChrRegs, 3))
			Cart.SelectChrPage(6, buffer.readu8(ChrRegs, 4))
			Cart.SelectChrPage(7, buffer.readu8(ChrRegs, 5))
		else
			Cart.SelectChrPage(0, buffer.readu8(ChrRegs, 2))
			Cart.SelectChrPage(1, buffer.readu8(ChrRegs, 3))
			Cart.SelectChrPage(2, buffer.readu8(ChrRegs, 4))
			Cart.SelectChrPage(3, buffer.readu8(ChrRegs, 5))
			Cart.SelectChrPage2x(2, Bank0)
			Cart.SelectChrPage2x(3, Bank1)
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x7EF5 then
			buffer.writeu8(ChrRegs, Address % 0x10, Value)
			UpdateChrBanking()
		elseif Address == 0x7EF6 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Vertical else Cartridge.Horizontal)
			ChrMode = bit32.rshift(bit32.band(Value, 0x02), 1)
			UpdateChrBanking()
		elseif Address <= 0x7EF9 then
			buffer.writeu8(RamPermission, Address % 0x10 - 7, Value)
			UpdateRamAccess()
		elseif Address <= 0x7EFC then
			if IsMapper82 then
				Cart.SelectPrgPage(Address - 0x7EFA, bit32.rshift(Value, 2))
			else
				-- Mapper 552: the 6 bank bits are reversed
				local Page = 0
				for Bit = 0, 5 do
					if bit32.btest(Value, bit32.lshift(1, Bit)) then
						Page += bit32.lshift(1, 5 - Bit)
					end
				end
				Cart.SelectPrgPage(Address - 0x7EFA, Page)
			end
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 2 do
			Write(buffer.readu8(RamPermission, Index))
		end
		for Index = 0, 5 do
			Write(buffer.readu8(ChrRegs, Index))
		end
		Write(ChrMode)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 2 do
			buffer.writeu8(RamPermission, Index, Read())
		end
		for Index = 0, 5 do
			buffer.writeu8(ChrRegs, Index, Read())
		end
		ChrMode = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(3, -1)
	UpdateRamAccess()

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
