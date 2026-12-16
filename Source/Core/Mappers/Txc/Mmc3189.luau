--!optimize 2

--[[
	Mapper 189, a port of MesenCE's MMC3_189 (an MMC3 subclass): $4120-$7FFF selects a 32 KB PRG bank
	(the register's nibbles OR'd) over MMC3's PRG banking; CHR, mirroring and IRQs are MMC3's.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.RegisterStart = 0x4120
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const BaseUpdateState = Core.UpdateState
	const BaseWriteRegister = Core.WriteRegister
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local PrgReg = 0

	function Core.UpdateState()
		BaseUpdateState()

		const PrgPage = bit32.bor(PrgReg, bit32.rshift(PrgReg, 4)) % 0x8 * 4
		Cart.SelectPrgPage(0, PrgPage)
		Cart.SelectPrgPage(1, PrgPage + 1)
		Cart.SelectPrgPage(2, PrgPage + 2)
		Cart.SelectPrgPage(3, PrgPage + 3)
	end

	function Core.WriteRegister(Address: number, Value: number)
		if Address <= 0x7FFF then
			PrgReg = Value
			Core.UpdateState()
		else
			BaseWriteRegister(Address, Value)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(PrgReg)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		PrgReg = Read()
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
