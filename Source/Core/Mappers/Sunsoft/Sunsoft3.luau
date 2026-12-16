--!optimize 2
--!native

--[[
	Mapper 67 (Sunsoft-3), a port of MesenCE's Sunsoft3: 16 KB PRG and 2 KB CHR banking, mirroring
	control and a 16-bit CPU-cycle IRQ counter (written high byte first) that fires and stops on underflow.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x800,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local IrqLatch = false
	local IrqEnabled = false
	local IrqCounter = 0

	const function CpuClock()
		if IrqEnabled then
			IrqCounter = (IrqCounter - 1) % 0x10000
			if IrqCounter == 0xFFFF then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function WriteRegister(Address: number, Value: number)
		const Register = bit32.band(Address, 0xF800)
		if Register == 0x8800 then
			Cart.SelectChrPage(0, Value)
		elseif Register == 0x9800 then
			Cart.SelectChrPage(1, Value)
		elseif Register == 0xA800 then
			Cart.SelectChrPage(2, Value)
		elseif Register == 0xB800 then
			Cart.SelectChrPage(3, Value)
		elseif Register == 0xC800 then
			-- First write: high byte, second write: low byte
			if IrqLatch then
				IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
			else
				IrqCounter = IrqCounter % 0x100 + Value * 0x100
			end
			IrqLatch = not IrqLatch
		elseif Register == 0xD800 then
			IrqEnabled = bit32.btest(Value, 0x10)
			IrqLatch = false
			Cart.ClearIrqSource(ExternalIrq)
		elseif Register == 0xE800 then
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
		elseif Register == 0xF800 then
			Cart.SelectPrgPage(0, Value)
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(if IrqLatch then 1 else 0)
		Write(if IrqEnabled then 1 else 0)
		Write(IrqCounter)
	end

	const function Deserialize(Read: () -> number)
		IrqLatch = Read() ~= 0
		IrqEnabled = Read() ~= 0
		IrqCounter = Read()
	end

	-- InitMapper
	Cart.SelectPrgPage(1, -1)

	return {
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
