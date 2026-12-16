--!optimize 2

--[[
	Mapper 63 (NTDEC multicart / BMC-63), a port of MesenCE's Bmc63: the write address selects 8 KB PRG banks
	(with $8000-$BFFF open bus when bits 8-9 are both set) and the mirroring.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local OpenBus = false

	const function WriteRegister(Address: number, _Value: number)
		OpenBus = bit32.band(Address, 0x0300) == 0x0300

		const Bank = bit32.band(bit32.rshift(Address, 1), 0x1FC)
		const InnerBank = bit32.band(bit32.rshift(Address, 1), 0x02)
		const Mode32K = bit32.btest(Address, 0x02)

		if OpenBus then
			Cart.RemoveCpuMemoryMapping(0x8000, 0xBFFF)
		else
			Cart.SelectPrgPage(0, bit32.bor(Bank, if Mode32K then 0x0 else InnerBank))
			Cart.SelectPrgPage(1, bit32.bor(Bank, if Mode32K then 0x1 else bit32.bor(InnerBank, 0x1)))
		end
		Cart.SelectPrgPage(2, bit32.bor(Bank, if Mode32K then 0x2 else InnerBank))
		if bit32.btest(Address, 0x800) then
			Cart.SelectPrgPage(3, bit32.bor(bit32.band(Address, 0x07C), if bit32.btest(Address, 0x06) then 0x03 else 0x01))
		else
			Cart.SelectPrgPage(3, bit32.bor(Bank, if Mode32K then 0x03 else bit32.bor(InnerBank, 0x01)))
		end

		Cart.SetMirroringType(if bit32.btest(Address, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
	end

	const function Init()
		WriteRegister(0x8000, 0)
	end

	const function Reset(_SoftReset: boolean)
		OpenBus = false
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if OpenBus then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		OpenBus = Read() ~= 0
	end

	return {
		Init = Init,
		Reset = Reset,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
