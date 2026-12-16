--!optimize 2
--!native

--[[
	Mapper 114, a port of MesenCE's MMC3_114: MMC3 (revision A IRQs) with shuffled register addresses, a
	scrambled register index and a $5000-$7FFF 16 KB PRG override register.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const ExternalIrq = 1
-- Register index scramble of $A000 writes
const Security = { [0] = 0, 3, 1, 5, 6, 7, 2, 4 }

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x5000
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseInit = Core.Init
	const BaseUpdatePrgMapping = Core.UpdatePrgMapping
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExRegs0 = 0
	local ExRegs1 = 0

	function Core.Init()
		BaseInit()
		ExRegs0 = 0
		ExRegs1 = 0
		-- MesenCE's ForceMmc3RevAIrqs override
		State.ForceRevAIrqs = true
	end

	function Core.UpdatePrgMapping()
		if bit32.btest(ExRegs0, 0x80) then
			Cart.SelectPrgPage2x(0, (ExRegs0 % 0x10) * 2)
			Cart.SelectPrgPage2x(1, (ExRegs0 % 0x10) * 2)
		else
			BaseUpdatePrgMapping()
		end
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			ExRegs0 = Value
			Core.UpdatePrgMapping()
			return
		end

		const Register = bit32.band(Address, 0xE001)
		if Register == 0x8001 then
			BaseWriteRegister(0xA000, Value)
		elseif Register == 0xA000 then
			BaseWriteRegister(0x8000, bit32.band(Value, 0xC0) + Security[Value % 8])
			ExRegs1 = 1
		elseif Register == 0xA001 then
			Cart.SyncPpuForWrite()
			State.IrqReloadValue = Value
		elseif Register == 0xC000 then
			if ExRegs1 ~= 0 then
				ExRegs1 = 0
				BaseWriteRegister(0x8001, Value)
			end
		elseif Register == 0xC001 then
			Cart.SyncPpuForWrite()
			State.IrqReload = true
		elseif Register == 0xE000 then
			Cart.SyncPpuForWrite()
			Cart.ClearIrqSource(ExternalIrq)
			State.IrqEnabled = false
		elseif Register == 0xE001 then
			Cart.SyncPpuForWrite()
			State.IrqEnabled = true
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExRegs0)
		Write(ExRegs1)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExRegs0 = Read()
		ExRegs1 = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
