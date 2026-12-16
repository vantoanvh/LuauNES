--!optimize 2
--!native

--[[
	Mapper 245, a port of MesenCE's MMC3_245: MMC3 whose CHR register 0 bit 1 selects the 512 KB PRG
	half; CHR RAM boards swap fixed 4 KB halves with the CHR mode.
]]

const Cartridge = require("@Core/Cartridge")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const State = Core.State
	const Registers = State.Registers
	const BaseUpdateState = Core.UpdateState

	function Core.UpdateState()
		BaseUpdateState()

		if Cart.HasChrRam() then
			if State.ChrMode ~= 0 then
				Cart.SelectChrPage4x(0, 4)
				Cart.SelectChrPage4x(1, 0)
			else
				Cart.SelectChrPage4x(0, 0)
				Cart.SelectChrPage4x(1, 4)
			end
		end
	end

	function Core.UpdatePrgMapping()
		const OrValue = if bit32.btest(Registers[0], 0x02) then 0x40 else 0x00
		Registers[6] = bit32.band(Registers[6], 0x3F) + OrValue
		Registers[7] = bit32.band(Registers[7], 0x3F) + OrValue

		-- -1 is MesenCE's uint16 0xFFFF (the last page)
		const LastPageInBlock = if Cart.GetPrgPageCount() >= 0x40 then 0x3F + OrValue else -1
		const SelectPrgPage = Core.SelectPrgPage
		if State.PrgMode == 0 then
			SelectPrgPage(0, Registers[6])
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, LastPageInBlock - 1)
			SelectPrgPage(3, LastPageInBlock)
		elseif State.PrgMode == 1 then
			SelectPrgPage(0, LastPageInBlock - 1)
			SelectPrgPage(1, Registers[7])
			SelectPrgPage(2, Registers[6])
			SelectPrgPage(3, LastPageInBlock)
		end
	end

	return Core.CreateHooks()
end

return {
	Configure = Mmc3.Configure,
	Create = Create,
}
