--!optimize 2
--!native

--[[
	A12 rise filter shared by the mappers that count PPU A12 rises, a port of MesenCE's A12Watcher: a rise
	counts after A12 stayed low for more than MinDelay PPU cycles, measured in PPU frame cycles.

	Design Notes
		MesenCE assumes the NTSC frame length when the frame cycle wraps, in every region. The low time is a
		uint32_t and wraps as one. Falls are not reported: no mapper using this port reads them.
]]

const FrameCycles = 89342
const Uint32Range = 0x100000000

export type A12Watcher = {
	UpdateVramAddress: (Address: number, FrameCycle: number) -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

-- UpdateVramAddress returns whether the address change is a filtered rise
const function New(MinDelay: number): A12Watcher
	local LastCycle = 0
	local CyclesDown = 0

	const function UpdateVramAddress(Address: number, FrameCycle: number): boolean
		local IsRise = false

		if CyclesDown > 0 then
			if LastCycle > FrameCycle then
				CyclesDown = (CyclesDown + FrameCycles - LastCycle + FrameCycle) % Uint32Range
			else
				CyclesDown = (CyclesDown + FrameCycle - LastCycle) % Uint32Range
			end
		end

		if not bit32.btest(Address, 0x1000) then
			if CyclesDown == 0 then
				CyclesDown = 1
			end
		else
			IsRise = CyclesDown > MinDelay
			CyclesDown = 0
		end
		LastCycle = FrameCycle

		return IsRise
	end

	const function Serialize(Write: (Value: number) -> ())
		Write(LastCycle)
		Write(CyclesDown)
	end

	const function Deserialize(Read: () -> number)
		LastCycle = Read()
		CyclesDown = Read()
	end

	return {
		UpdateVramAddress = UpdateVramAddress,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return New
