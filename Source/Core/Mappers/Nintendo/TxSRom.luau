--!optimize 2
--!native

--[[
	Mapper 118 (TKSROM/TLSROM), a port of MesenCE's TxSRom: MMC3 whose CHR bank registers' bit 7 also
	selects the nametable of the matching screen quarter ($A000 mirroring is disabled).
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("./Mmc3")

const function UpdateMirroring() end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const BaseWriteRegister = Core.WriteRegister

	Core.UpdateMirroring = UpdateMirroring

	function Core.WriteRegister(Address: number, Value: number)
		if bit32.band(Address, 0xE001) == 0x8001 then
			const Nametable = bit32.rshift(Value, 7)
			const Register = State.CurrentRegister
			if State.ChrMode == 0 then
				if Register == 0 then
					Cart.SetNametable(0, Nametable)
					Cart.SetNametable(1, Nametable)
				elseif Register == 1 then
					Cart.SetNametable(2, Nametable)
					Cart.SetNametable(3, Nametable)
				end
			elseif Register >= 2 and Register <= 5 then
				Cart.SetNametable(Register - 2, Nametable)
			end
		end
		BaseWriteRegister(Address, Value)
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
