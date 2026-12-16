--!optimize 2
--!native

--[[
	Mapper 303 (Kaiser KS7017), a port of MesenCE's Kaiser7017: address-latched 16 KB PRG bank applied by a
	$5100 write, mirroring at $4025 and a 16-bit CPU-cycle IRQ down-counter acknowledged by reading $4030.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const ExternalIrq = 1

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
		AllowRegisterRead = true,
		RegisterStart = 0x4020,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	local PrgRegister = 0
	local Mirroring = Cartridge.Vertical
	local IrqCounter = 0
	local IrqEnabled = false

	const function UpdateState()
		Cart.SelectPrgPage(0, PrgRegister)
		Cart.SelectPrgPage(1, 2)
		Cart.SetMirroringType(Mirroring)
	end

	const function Init()
		Cart.RemoveRegisterRange(0x4020, 0x5FFF, Cartridge.RegisterRead)
		Cart.AddRegisterRange(0x4030, 0x4030, Cartridge.RegisterRead)

		Cart.SelectChrPage(0, 0)

		PrgRegister = 0
		Mirroring = Cartridge.Vertical
		IrqCounter = 0
		IrqEnabled = false

		UpdateState()
	end

	const function CpuClock()
		if IrqEnabled and IrqCounter ~= 0 then
			IrqCounter -= 1
			if IrqCounter == 0 then
				IrqEnabled = false
				Cart.SetIrqSource(ExternalIrq)
			end
		end
	end

	const function ReadRegister(_Address: number): number
		const IrqPending = Cart.HasIrqSource(ExternalIrq)
		Cart.ClearIrqSource(ExternalIrq)
		return if IrqPending then 0x01 else 0x00
	end

	const function WriteRegister(Address: number, Value: number)
		const Page = bit32.band(Address, 0xFF00)
		if Page == 0x4A00 then
			PrgRegister = bit32.bor(bit32.rshift(Address, 2) % 0x4, bit32.band(bit32.rshift(Address, 4), 0x04))
		elseif Page == 0x5100 then
			UpdateState()
		elseif Address == 0x4020 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqCounter = bit32.band(IrqCounter, 0xFF00) + Value
		elseif Address == 0x4021 then
			Cart.ClearIrqSource(ExternalIrq)
			IrqCounter = IrqCounter % 0x100 + Value * 0x100
			IrqEnabled = true
		elseif Address == 0x4025 then
			Mirroring = if bit32.btest(Value, 0x08) then Cartridge.Horizontal else Cartridge.Vertical
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(PrgRegister)
		Write(Mirroring)
		Write(IrqCounter)
		Write(if IrqEnabled then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		PrgRegister = Read()
		Mirroring = Read()
		IrqCounter = Read()
		IrqEnabled = Read() ~= 0
	end

	return {
		Init = Init,
		CpuClock = CpuClock,
		ReadRegister = ReadRegister,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
