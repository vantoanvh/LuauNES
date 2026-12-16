--!optimize 2
--!native

--[[
	Mappers 6, 8 and 17 (Front Fareast / FFE copier modes), a port of MesenCE's FrontFareast: mirroring
	and CPU-cycle IRQ registers at $42FE-$4503; mappers 6 and 8 bank through $8000-$FFFF, mapper 17
	through $4504-$4517.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x2000,
		ChrPageSize = 0x400,
		ChrRamSize = 0x8000,
		RegisterStart = 0x42FE,
		RegisterEnd = 0x4517,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const MapperId = Cart.Info.MapperId

	local IrqCounter = 0
	local IrqEnabled = false
	local FfeAltMode = false

	const function Init()
		IrqCounter = 0
		IrqEnabled = false
		FfeAltMode = true

		if MapperId == 6 then
			Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)
			Cart.SelectPrgPage2x(0, 0)
			Cart.SelectPrgPage2x(1, 14)
		elseif MapperId == 8 then
			Cart.AddRegisterRange(0x8000, 0xFFFF, Cartridge.RegisterWrite)
			Cart.SelectPrgPage4x(0, 0)
		elseif MapperId == 17 then
			Cart.SelectPrgPage4x(0, -4)
		end
	end

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter + 1) % 0x10000
			if IrqCounter == 0 then
				Cart.SetIrqSource(ExternalIrq)
				IrqEnabled = false
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		if Address == 0x42FE then
			FfeAltMode = not bit32.btest(Value, 0x80)
			Cart.SetMirroringType(if bit32.btest(Value, 0x10) then Cartridge.ScreenBOnly else Cartridge.ScreenAOnly)
		elseif Address == 0x42FF then
			Cart.SetMirroringType(if bit32.btest(Value, 0x10) then Cartridge.Horizontal else Cartridge.Vertical)
		elseif Address == 0x4501 then
			IrqEnabled = false
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0x4502 then
			IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
			Cart.ClearIrqSource(ExternalIrq)
		elseif Address == 0x4503 then
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
			IrqEnabled = true
			Cart.ClearIrqSource(ExternalIrq)
		elseif MapperId == 6 then
			if Address >= 0x8000 then
				local ChrBank = Value
				if Cart.HasChrRam() or FfeAltMode then
					Cart.SelectPrgPage2x(0, bit32.band(Value, 0xFC) // 2)
					ChrBank = Value % 0x4
				end
				Cart.SelectChrPage8x(0, ChrBank * 8)
			end
		elseif MapperId == 8 then
			if Address >= 0x8000 then
				Cart.SelectPrgPage2x(0, bit32.band(Value, 0xF8) // 4)
				Cart.SelectChrPage8x(0, Value % 0x8 * 8)
			end
		elseif Address >= 0x4504 and Address <= 0x4507 then
			Cart.SelectPrgPage(Address - 0x4504, Value)
		elseif Address >= 0x4510 and Address <= 0x4517 then
			Cart.SelectChrPage(Address - 0x4510, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
		Write(if FfeAltMode then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
		FfeAltMode = Read() ~= 0
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
