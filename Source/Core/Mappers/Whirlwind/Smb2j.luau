--!optimize 2

--[[
	Mapper 304 (SMB2J pirate), a port of MesenCE's Smb2j: fixed 4 KB PRG pages with $5000-$7FFF showing
	the last three, an optional $4022 32 KB PRG bank select (64 KB+ PRG), and a 12-bit CPU cycle IRQ
	counter controlled through $4122.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x1000,
		ChrPageSize = 0x2000,
		RegisterStart = 0x4122,
		RegisterEnd = 0x4122,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqEnabled = false

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter + 1) % 0x1000
			if IrqCounter == 0 then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x4022 then
			Cart.SelectPrgPage4x(0, Value % 0x2 * 4)
			Cart.SelectPrgPage4x(1, Value % 0x2 * 4 + 4)
		elseif Address == 0x4122 then
			IrqEnabled = bit32.btest(Value, 0x03)
			IrqCounter = 0
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	-- InitMapper
	Cart.SelectPrgPage4x(0, 0)
	Cart.SelectPrgPage4x(1, 4)
	Cart.SelectChrPage(0, 0)

	if Cart.PrgSize >= 0x10000 then
		Cart.AddRegisterRange(0x4022, 0x4022, Cartridge.RegisterWrite)
	end

	const PrgPageCount = Cart.GetPrgPageCount()
	Cart.SetCpuMemoryMapping(0x5000, 0x5FFF, PrgPageCount - 3, Cartridge.PrgRom)
	Cart.SetCpuMemoryMapping(0x6000, 0x6FFF, PrgPageCount - 2, Cartridge.PrgRom)
	Cart.SetCpuMemoryMapping(0x7000, 0x7FFF, PrgPageCount - 1, Cartridge.PrgRom)

	IrqCounter = 0
	IrqEnabled = false

	return {
		WriteRegister = WriteRegister,
		CpuClock = CpuClock,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
