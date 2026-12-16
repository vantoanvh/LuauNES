--!optimize 2
--!native

--[[
	Mapper 301 (8157 multicart), a port of MesenCE's Bmc8157: inner/outer PRG banks, UNROM-like modes
	and mirroring decoded from the last write address; a DIP switch unmaps the second 512 KB.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		DipSwitchCount = 1,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local LastAddress = 0

	const function UpdateState()
		const InnerPrg0 = bit32.rshift(LastAddress, 2) % 0x8
		const InnerPrg1 = bit32.rshift(LastAddress, 7) % 0x2 + bit32.band(bit32.rshift(LastAddress, 8), 0x02)
		const Outer128Prg = bit32.rshift(LastAddress, 5) % 0x4
		const Outer512Prg = bit32.rshift(LastAddress, 8) % 0x2

		local BaseBank: number
		if InnerPrg1 == 0 then
			BaseBank = 0
		elseif InnerPrg1 == 1 then
			BaseBank = InnerPrg0
		else
			BaseBank = 7
		end

		if Outer512Prg ~= 0 and Cart.PrgSize <= 1024 * 512 and Cart.GetDipSwitches() ~= 0 then
			Cart.RemoveCpuMemoryMapping(0x8000, 0xFFFF)
		else
			const Outer = Outer512Prg * 0x40 + Outer128Prg * 8
			Cart.SelectPrgPage(0, Outer + InnerPrg0)
			Cart.SelectPrgPage(1, Outer + BaseBank)
			Cart.SetMirroringType(if bit32.btest(LastAddress, 0x02) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	const function Init()
		LastAddress = 0
		UpdateState()
		Cart.SelectChrPage(0, 0)
	end

	const function WriteRegister(Address: number, _Value: number)
		LastAddress = Address
		UpdateState()
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(LastAddress)
	end

	const function Deserialize(Read: () -> number)
		LastAddress = Read()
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
