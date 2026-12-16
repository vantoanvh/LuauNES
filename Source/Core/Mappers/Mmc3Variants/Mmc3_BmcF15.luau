--!optimize 2
--!native

--[[
	Mapper 259 (BMC-F-15), a port of MesenCE's MMC3_BmcF15: MMC3 IRQ/CHR with 16/32 KB PRG banks from a
	$6000-$7FFF register (writable while work RAM is enabled).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseInit = Core.Init
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ExReg = 0

	function Core.Init()
		Cart.AddRegisterRange(0x6000, 0xFFFF, Cartridge.RegisterWrite)
		ExReg = 0
		BaseInit()
	end

	function Core.UpdatePrgMapping()
		const Bank = ExReg % 0x10
		const Mode = bit32.rshift(bit32.band(ExReg, 0x08), 3)
		const MaskedBank = bit32.band(Bank, bit32.bnot(Mode))
		Cart.SelectPrgPage2x(0, MaskedBank * 2)
		Cart.SelectPrgPage2x(1, bit32.bor(MaskedBank, Mode) * 2)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address < 0x8000 then
			if bit32.btest(State.RegA001, 0x80) then
				ExReg = Value % 0x10
				Core.UpdatePrgMapping()
			end
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(ExReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ExReg = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
