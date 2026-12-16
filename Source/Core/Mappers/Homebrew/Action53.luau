--!optimize 2
--!native

--[[
	Mapper 28 (Action 53), a port of MesenCE's Action53: a register select at $5000-$5FFF and four registers
	at $8000-$FFFF (CHR bank, inner PRG bank, mode, outer PRG bank) giving UNROM/AOROM-like game sizes.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")

const OuterMasks = { 0x1FE, 0x1FC, 0x1F8, 0x1F0 }
const InnerMasks = { 0x01, 0x03, 0x07, 0x0F }

const function Configure(_Info: RomLoader.RomInfo): Cartridge.Config
	return {
		PrgPageSize = 0x4000,
		ChrPageSize = 0x2000,
	}
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	-- Registers 0-3 at indices 1-4
	const Registers: { number } = table.create(4, 0)

	local SelectedRegister = 0
	local MirroringBit = 0

	const function UpdateState()
		const Mode = Registers[3]

		local Mirroring = Mode % 0x4
		if not bit32.btest(Mirroring, 0x02) then
			Mirroring = MirroringBit
		end

		if Mirroring == 0 then
			Cart.SetMirroringType(Cartridge.ScreenAOnly)
		elseif Mirroring == 1 then
			Cart.SetMirroringType(Cartridge.ScreenBOnly)
		elseif Mirroring == 2 then
			Cart.SetMirroringType(Cartridge.Vertical)
		else
			Cart.SetMirroringType(Cartridge.Horizontal)
		end

		const GameSize = bit32.rshift(bit32.band(Mode, 0x30), 4)
		const PrgSize = bit32.btest(Mode, 0x08)
		const SlotSelect = bit32.rshift(bit32.band(Mode, 0x04), 2)
		const ChrSelect = Registers[1] % 0x4
		const PrgSelect = Registers[2] % 0x10
		const OuterPrgSelect = Registers[4] * 2
		const OuterMask = OuterMasks[GameSize + 1]
		const InnerMask = InnerMasks[GameSize + 1]

		Cart.SelectChrPage(0, ChrSelect)

		if PrgSize then
			Cart.SelectPrgPage(if SlotSelect ~= 0 then 0 else 1, bit32.bor(bit32.band(OuterPrgSelect, OuterMask), bit32.band(PrgSelect, InnerMask)))
			Cart.SelectPrgPage(if SlotSelect ~= 0 then 1 else 0, bit32.bor(bit32.band(OuterPrgSelect, 0x1FE), SlotSelect))
		else
			const InnerSelect = PrgSelect * 2
			Cart.SelectPrgPage(0, bit32.bor(bit32.band(OuterPrgSelect, OuterMask), bit32.band(InnerSelect, InnerMask)))
			Cart.SelectPrgPage(1, bit32.bor(bit32.band(OuterPrgSelect, OuterMask), bit32.band(bit32.bor(InnerSelect, 0x01), InnerMask)))
		end
	end

	const function Init()
		SelectedRegister = 0
		MirroringBit = 0
		for Index = 1, 4 do
			Registers[Index] = 0
		end

		Cart.AddRegisterRange(0x5000, 0x5FFF, Cartridge.RegisterWrite)

		Cart.SelectPrgPage(1, -1)
	end

	const function WriteRegister(Address: number, Value: number)
		if Address <= 0x5FFF then
			SelectedRegister = bit32.bor(bit32.rshift(bit32.band(Value, 0x80), 6), Value % 0x2)
		elseif Address >= 0x8000 then
			if SelectedRegister <= 1 then
				MirroringBit = bit32.rshift(Value, 4) % 0x2
			elseif SelectedRegister == 2 then
				MirroringBit = Value % 0x2
			end

			Registers[SelectedRegister + 1] = Value
			UpdateState()
		end
	end

	const function Serialize(Write: (Value: number) -> ())
		for Index = 1, 4 do
			Write(Registers[Index])
		end
		Write(SelectedRegister)
		Write(MirroringBit)
	end

	const function Deserialize(Read: () -> number)
		for Index = 1, 4 do
			Registers[Index] = Read()
		end
		SelectedRegister = Read()
		MirroringBit = Read()
	end

	return {
		Init = Init,
		WriteRegister = WriteRegister,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return {
	Configure = Configure,
	Create = Create,
}
