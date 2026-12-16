--!optimize 2
--!native

--[[
	Mapper 222, a port of MesenCE's Mapper222: VRC-like 8 KB PRG and 1 KB CHR registers, and an IRQ counter
	that counts filtered A12 rises (MesenCE's A12Watcher, measured in PPU frame cycles) up to 240.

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

	const A12 = A12Watcher(A12MinDelay)

	const function Init()
		IrqCounter = 0

		Cart.SelectPrgPage2x(1, -2)
	end

	const function VramAddressChange(Address: number)
		if A12.UpdateVramAddress(Address, Cart.GetPpuFrameCycle()) and IrqCounter ~= 0 then
			IrqCounter += 1

			if IrqCounter >= 240 then
				Cart.SetIrqSource(ExternalIrq)
				IrqCounter = 0
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF003)

		if Register == 0x8000 then
			Cart.SelectPrgPage(0, Value)
		elseif Register == 0x9000 then
			Cart.SetMirroringType(if bit32.btest(Value, 0x01) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Register == 0xA000 then
			Cart.SelectPrgPage(1, Value)
		elseif Register == 0xB000 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0xB002 then
			Cart.SelectChrPage(1, Value)
		elseif Register == 0xC000 then
			Cart.SelectChrPage(2, Value)
		elseif Register == 0xC002 then
			Cart.SelectChrPage(3, Value)
		elseif Register == 0xD000 then
			Cart.SelectChrPage(4, Value)
		elseif Register == 0xD002 then
			Cart.SelectChrPage(5, Value)
		elseif Register == 0xE000 then
			Cart.SelectChrPage(6, Value)
		elseif Register == 0xE002 then
			Cart.SelectChrPage(7, Value)
		elseif Register == 0xF000 then
			IrqCounter = Value
			Cart.ClearIrqSource(ExternalIrq)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		A12.Serialize(Write)
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		A12.Deserialize(Read)
		IrqCounter = Read()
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
