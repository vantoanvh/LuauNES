--!optimize 2
--!native

--[[
	Mapper 163 (Nanjing), a port of MesenCE's Nanjing: 32 KB PRG banks from registers at $5000-$5FFF, FCEUX's
	copy protection reads, and automatic 4 KB CHR switching at scanlines 127 and 239 (after dot 256).

	Design Notes
		The CHR switching raises no IRQ, so the PPU runs batched (GetDotsUntilIrq is math.huge).
		MesenCE's PPU scanline and dot come from the frame cycle ((scanline + 1) * 341 + dot).
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x8000,
		ChrPageSize = 0x1000,
		AllowRegisterRead = true,
		RegisterStart = 0x5000,
		RegisterEnd = 0x5FFF,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Registers: { number } = table.create(5, 0)

	Registers[0] = 0

	local Toggle = false
	local AutoSwitchChr = false

	const function UpdateState()
		const PrgPage = Registers[0] % 0x10 + Registers[2] % 0x10 * 0x10

		AutoSwitchChr = bit32.btest(Registers[0], 0x80)

		Cart.SelectPrgPage(0, PrgPage)
	end

	const function Init()
		for Index = 0, 4 do
			Registers[Index] = 0
		end

		AutoSwitchChr = false

		-- "Initial value of this register is 1, initial value of "trigger" is 0."
		Toggle = true
		Registers[4] = 0

		Cart.SelectPrgPage(0, 0)
		Cart.SelectChrPage(0, 0)
		Cart.SelectChrPage(1, 0)
	end

	const function WriteRegister(Address: number, Value: number)
		-- "(Address is masked with 0x7300, except for 5101)"
		if Address == 0x5101 then
			if Registers[4] ~= 0 and Value == 0 then
				-- "If the value of this register is changed from nonzero to zero, "trigger" is toggled (XORed with 1)"
				Toggle = not Toggle
			end

			Registers[4] = Value
		elseif Address == 0x5100 and Value == 6 then
			Cart.SelectPrgPage(0, 3)
		else
			const Register = bit32.band(Address, 0x7300)

			if Register == 0x5000 then
				Registers[0] = Value

				if not bit32.btest(Value, 0x80) and Cart.GetPpuFrameCycle() // 341 - 1 < 128 then
					Cart.SelectChrPage(0, 0)
					Cart.SelectChrPage(1, 1)
				end

				UpdateState()
			elseif Register == 0x5100 then
				Registers[1] = Value

				if Value == 6 then
					Cart.SelectPrgPage(0, 3)
				end
			elseif Register == 0x5200 then
				Registers[2] = Value
				UpdateState()
			elseif Register == 0x5300 then
				Registers[3] = Value
			end
		end
	end

	-- Copy protection, based on FCEUX's implementation
	const function ReadRegister(Address: number): number
		const Register = bit32.band(Address, 0x7700)

		if Register == 0x5100 then
			return bit32.bor(Registers[3], Registers[1], Registers[0], bit32.bxor(Registers[2], 0xFF))
		elseif Register == 0x5500 then
			if Toggle then
				return bit32.bor(Registers[3], Registers[0])
			end

			return 0
		end

		return 4
	end

	-- Register reads are below $6000
	const function IsReadPlain(_Address: number): boolean
		return true
	end

	const function VramAddressChange(_Address: number)
		if AutoSwitchChr then
			const FrameCycle = Cart.GetPpuFrameCycle()

			if FrameCycle % 341 > 256 then
				const Scanline = FrameCycle // 341 - 1

				if Scanline == 239 then
					Cart.SelectChrPage(0, 0)
					Cart.SelectChrPage(1, 0)
				elseif Scanline == 127 then
					Cart.SelectChrPage(0, 1)
					Cart.SelectChrPage(1, 1)
				end
			end
		end
	end

	const function GetDotsUntilIrq(): number
		return math.huge
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 0, 4 do
			Write(Registers[Index])
		end

		Write(if Toggle then 1 else 0)
		Write(if AutoSwitchChr then 1 else 0)
	end

	const function Deserialize(Read: () -> number)
		for Index = 0, 4 do
			Registers[Index] = Read()
		end

		Toggle = Read() ~= 0
		AutoSwitchChr = Read() ~= 0
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		ReadRegister = ReadRegister,
		IsReadPlain = IsReadPlain,
		VramAddressChange = VramAddressChange,
		GetDotsUntilIrq = GetDotsUntilIrq,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
