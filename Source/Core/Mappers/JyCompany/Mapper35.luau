--!optimize 2

--[[
	Mapper 35 (J.Y. Company SC-127), a port of MesenCE's Mapper35: 8 KB PRG and 1 KB CHR banks, and an
	A12 IRQ counter that counts down while enabled and disables itself at 0.

	Owned State
		A12: MesenCE's A12Watcher (A12 rises count after more than 10 PPU dots low).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const A12Watcher = require("@Core/Mappers/A12Watcher")

const ExternalIrq = 1
const A12MinDelay = 10

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x0400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqEnabled = false

	const A12 = A12Watcher(A12MinDelay)

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF007)
		if Register >= 0x8000 and Register <= 0x8003 then
			Cart.SelectPrgPage(Address % 0x4, Value)
		elseif Register >= 0x9000 and Register <= 0x9007 then
			Cart.SelectChrPage(Address % 0x8, Value)
		elseif Register == 0xC002 then
			IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xC003 then
			IrqEnabled = true
		elseif Register == 0xC005 then
			IrqCounter = Value
		elseif Register == 0xD001 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		end
	end

	const function VramAddressChange(Address: number)
		-- MMC3-style A12 IRQ counter
		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) and IrqEnabled then
			IrqCounter = (IrqCounter - 1) % 0x100
			if IrqCounter == 0 then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	-- A12Watcher's rises (over 10 dots low) all pass the MMC3 filter the PPU's bound counts
	const function GetDotsUntilIrq(): number
		if not IrqEnabled then
			return math.huge
		end
		return Cart.GetDotsUntilA12Rises(if IrqCounter == 0 then 256 else IrqCounter)
	end

	const function Serialize(Write: (Value: number) -> ())
		A12.Serialize(Write)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		A12.Deserialize(Read)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	-- InitMapper
	Cart.SelectPrgPage(3, -1)

	return {
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
