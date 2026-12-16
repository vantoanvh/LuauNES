--!optimize 2
--!native

--[[
	Mapper 226 (76-in-1 and similar multicarts), a port of MesenCE's Mapper226: two registers select the
	PRG bank (16 KB or 32 KB) and the mirroring; a soft reset returns to the first banks.

	NewCore builds the state and behavior for reuse by Mapper 233 (a MesenCE subclass): GetPrgPage, Reset,
	Serialize and Deserialize can be replaced before CreateHooks, as MesenCE's virtual overrides.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

export type Core = {
	Registers: { number },
	GetPrgPage: () -> number,
	UpdatePrg: () -> (),
	Reset: (SoftReset: boolean) -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
	CreateHooks: () -> Cartridge.Hooks,
}

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function NewCore(Cart: Cartridge.Cart): Core
	const Registers = { [0] = 0, 0 }
	const Core = {} :: Core

	Core.Registers = Registers

	function Core.GetPrgPage(): number
		return Registers[0] % 0x20 + bit32.rshift(bit32.band(Registers[0], 0x80), 2) + Registers[1] % 0x2 * 0x40
	end

	function Core.UpdatePrg()
		const PrgPage = Core.GetPrgPage()

		if bit32.btest(Registers[0], 0x20) then
			Cart.SelectPrgPage(0, PrgPage)
			Cart.SelectPrgPage(1, PrgPage)
		else
			Cart.SelectPrgPage(0, bit32.band(PrgPage, 0xFE))
			Cart.SelectPrgPage(1, bit32.band(PrgPage, 0xFE) + 1)
		end
	end

	function Core.Reset(SoftReset: boolean)
		if SoftReset then
			Registers[0] = 0
			Registers[1] = 0

			Cart.SelectPrgPage(0, 0)
			Cart.SelectPrgPage(1, 1)
			Cart.SelectChrPage(0, 0)
		end
	end

	function Core.Serialize(Write: (Value: number) -> ())
		Write(Registers[0])
		Write(Registers[1])
	end

	function Core.Deserialize(Read: () -> number)
		Registers[0] = Read()
		Registers[1] = Read()
	end

	function Core.CreateHooks(): Cartridge.Hooks
		const function Init()
			Registers[0] = 0
			Registers[1] = 0

			Cart.SelectPrgPage(0, 0)
			Cart.SelectPrgPage(1, 1)
			Cart.SelectChrPage(0, 0)
		end

		const function WriteRegister(Address: number, Value: number)
			const Register = bit32.band(Address, 0x8001)

			if Register == 0x8000 then
				Registers[0] = Value
			elseif Register == 0x8001 then
				Registers[1] = Value
			end

			Core.UpdatePrg()

			Cart.SetMirroringType(if bit32.btest(Registers[0], 0x40) then Cartridge.Vertical else Cartridge.Horizontal)
		end

		return {
			Init = Init,
			Reset = Core.Reset,
			WriteRegister = WriteRegister,
			Serialize = Core.Serialize,
			Deserialize = Core.Deserialize,
		}
	end

	return Core
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	return NewCore(Cart).CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
	NewCore = NewCore,
}
