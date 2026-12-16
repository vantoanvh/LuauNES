--!optimize 2
--!native

--[[
	Mapper 117, a port of MesenCE's Mapper117: 8 KB PRG and 1 KB CHR banks, and an IRQ counter that
	decrements on filtered A12 rises (MesenCE's A12Watcher, measured in PPU frame cycles).

	Design Notes
		The A12 watcher needs every VRAM address change (its low time spans frames), so the PPU runs in
		step with the CPU.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const A12Watcher = require("@Core/Mappers/A12Watcher")

const ExternalIrq = 1
const A12MinDelay = 10

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqCounter = 0
	local IrqReloadValue = 0
	local IrqEnabled = false
	local IrqEnabledAlt = false

	const A12 = A12Watcher(A12MinDelay)

	const function Init()
		IrqEnabled = false
		IrqEnabledAlt = false
		IrqCounter = 0
		IrqReloadValue = 0

		Cart.SelectPrgPage4x(0, -4)
	end

	const function VramAddressChange(Address: number)
		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) and IrqEnabled and IrqEnabledAlt and IrqCounter ~= 0 then
			IrqCounter -= 1

			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
				IrqEnabledAlt = false
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address >= 0x8000 and Address <= 0x8003 then
			Cart.SelectPrgPage(Address % 0x4, Value)
		elseif Address >= 0xA000 and Address <= 0xA007 then
			Cart.SelectChrPage(Address % 0x8, Value)
		elseif Address == 0xC001 then
			IrqReloadValue = Value
		elseif Address == 0xC002 then
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0xC003 then
			IrqCounter = IrqReloadValue
			IrqEnabledAlt = true
		elseif Address == 0xD000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Address == 0xE000 then
			IrqEnabled = bit32.btest(Value, 0x01)
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		A12.Serialize(Write)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(if IrqEnabledAlt then 1 else 0)
		Write(IrqReloadValue)
	end

	const function Deserialize(Read: () -> number)
		A12.Deserialize(Read)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		IrqEnabledAlt = Read() ~= 0
		IrqReloadValue = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		VramAddressChange = VramAddressChange,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
