--!optimize 2
--!native

--[[
	The PPU's I/O data latch: register accesses drive all or some of its bits, and the bits nothing drove for
	more than 3 frames decay to 0 (a port of MesenCE's NesPpu::SetOpenBus/ApplyOpenBus).
]]

export type PpuOpenBus = {
	Get: () -> number,
	-- A register write drives every bit
	Drive: (Value: number, Frame: number) -> (),
	-- A register read: the bits of Mask come from the latch, the others from Value (which drives them)
	Apply: (Mask: number, Value: number, Frame: number) -> number,
	Reset: () -> (),
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function New(): PpuOpenBus
	local Latch = 0
	-- The frame each bit was last driven in
	const DrivenFrames: { number } = table.create(8, 0)

	const function Get(): number
		return Latch
	end

	const function Drive(Value: number, Frame: number)
		Latch = Value

		for Bit = 1, 8 do
			DrivenFrames[Bit] = Frame
		end
	end

	const function Apply(Mask: number, Value: number, Frame: number): number
		local Kept = 0

		for Bit = 1, 8 do
			if not bit32.btest(Mask, bit32.lshift(1, Bit - 1)) then
				DrivenFrames[Bit] = Frame
			elseif Frame - DrivenFrames[Bit] <= 3 then
				Kept += bit32.lshift(1, Bit - 1)
			end
		end

		Latch = bit32.bor(bit32.band(Latch, Kept), bit32.band(Value, bit32.bnot(Mask))) % 0x100

		return bit32.bor(Value, bit32.band(Latch, Mask))
	end

	const function Reset()
		Drive(0, 0)
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(Latch)

		for Bit = 1, 8 do
			Write(DrivenFrames[Bit])
		end
	end

	const function Deserialize(Read: () -> number)
		Latch = Read()

		for Bit = 1, 8 do
			DrivenFrames[Bit] = Read()
		end
	end

	return {
		Get = Get,
		Drive = Drive,
		Apply = Apply,
		Reset = Reset,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return New
