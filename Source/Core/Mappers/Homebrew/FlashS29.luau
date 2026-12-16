--!optimize 2
--!native

--[[
	Spansion S29 flash chip, a port of MesenCE's FlashS29 (used by Rainbow for PRG and CHR ROM): the unlock
	command sequences for byte programming (also through unlock bypass), sector and chip erase, and software
	ID mode, acting on a region of Cart.Memory. The chip model follows the region size.

	Design Notes
		MesenCE's sector erase clears 64 KB from the sector start without a bounds check; here the erase stops at
		the end of the region (MesenCE writes past its buffer there).
]]

const WaitingForCommand = 0
const WriteMode = 1
const EraseMode = 2

-- ChipModel (MesenCE's default for other sizes is the first, S29AL008)
const S29AL008 = 0
const S29AL016 = 1
const S29JL032 = 2
const S29GL064S = 3

-- Sizes (KB) of the sectors the last 64 KB is split into
const BootSectorSizes = {
	[S29AL008] = { 32, 8, 8, 16 },
	[S29AL016] = { 32, 8, 8, 16 },
	[S29JL032] = { 8, 8, 8, 8, 8, 8, 8, 8 },
	[S29GL064S] = { 8, 8, 8, 8, 8, 8, 8, 8 },
}

export type Flash = {
	-- The software ID byte (only meaningful in software ID mode)
	Read: (Address: number) -> number,
	Write: (Address: number, Value: number) -> (),
	IsSoftwareIdMode: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function New(Memory: buffer, Base: number, Size: number): Flash
	const Model = if Size == 0x200000 then S29AL016 elseif Size == 0x400000 then S29JL032 elseif Size == 0x800000 then S29GL064S else S29AL008

	local Mode = WaitingForCommand
	local Cycle = 0
	local SoftwareId = false
	local UnlockBypass = false

	const function ResetState()
		Mode = WaitingForCommand
		Cycle = 0
	end

	const function Fill(Offset: number, Count: number)
		const Length = math.min(Count, Size - Offset)
		if Length > 0 then
			buffer.fill(Memory, Base + Offset, 0xFF, Length)
		end
	end

	const function ProcessUnlockBypassMode(Value: number)
		if Cycle == 0 then
			if Value == 0xA0 then
				-- 1st write of unlock bypass write
				Mode = WriteMode
			elseif Value == 0x90 then
				-- 1st write of unlock bypass reset
				Cycle += 1
			else
				ResetState()
			end
		elseif Cycle == 1 then
			if Value == 0x00 then
				-- 2nd write of unlock bypass reset
				UnlockBypass = false
			end
			ResetState()
		end
	end

	const function Read(Address: number): number
		const Offset = Address % 0x200
		if Offset == 0x00 then
			return 0x01
		elseif Offset == 0x02 then
			return if Model == S29AL008 then 0x5B elseif Model == S29AL016 then 0x49 else 0x7E
		elseif Offset == 0x1C then
			return if Model == S29JL032 then 0x0A elseif Model == S29GL064S then 0x10 else 0xFF
		elseif Offset == 0x1E then
			return if Model == S29JL032 or Model == S29GL064S then 0x00 else 0xFF
		end
		return 0xFF
	end

	const function EraseSector(Address: number)
		const PageCount = Size // 0x10000
		const Page = Address // 0x10000
		if Page == PageCount - 1 then
			-- The last 64 KB is split into smaller sectors; an address in the first one erases nothing
			const OffsetKb = Address % 0x10000 // 1024
			local SectorOffset = 0
			local SectorSize = 0
			for _, Sectors in BootSectorSizes[Model] do
				if SectorOffset + Sectors > OffsetKb then
					break
				end
				SectorOffset += Sectors
				SectorSize = Sectors
			end
			Fill(Page * 0x10000 + SectorOffset * 1024, SectorSize * 1024)
		else
			Fill(Page * 0x10000, 0x10000)
		end
	end

	const function Write(Address: number, Value: number)
		const Command = Address % 0x1000
		if Mode == WaitingForCommand then
			if UnlockBypass then
				ProcessUnlockBypassMode(Value)
				return
			end

			if Cycle == 0 then
				if Command == 0xAAA and Value == 0xAA then
					-- 1st write, $AAA = $AA
					Cycle += 1
				elseif Value == 0xF0 then
					-- Software ID exit
					ResetState()
					SoftwareId = false
				end
			elseif Cycle == 1 and Command == 0x555 and Value == 0x55 then
				-- 2nd write, $555 = $55
				Cycle += 1
			elseif Cycle == 2 and Command == 0xAAA then
				-- 3rd write, the command type
				Cycle += 1
				if Value == 0x20 then
					ResetState()
					UnlockBypass = true
				elseif Value == 0x80 then
					Mode = EraseMode
				elseif Value == 0x90 then
					ResetState()
					SoftwareId = true
				elseif Value == 0xA0 then
					Mode = WriteMode
				elseif Value == 0xF0 then
					ResetState()
					SoftwareId = false
				end
			else
				Cycle = 0
			end
		elseif Mode == WriteMode then
			-- Programming only clears bits
			if Address < Size then
				buffer.writeu8(Memory, Base + Address, bit32.band(buffer.readu8(Memory, Base + Address), Value))
			end
			ResetState()
		elseif Cycle == 3 then
			-- 4th write of the erase command, $AAA = $AA
			if Command == 0xAAA and Value == 0xAA then
				Cycle += 1
			else
				ResetState()
			end
		elseif Cycle == 4 then
			-- 5th write of the erase command, $555 = $55
			if Command == 0x555 and Value == 0x55 then
				Cycle += 1
			else
				ResetState()
			end
		elseif Cycle == 5 then
			if Command == 0xAAA and Value == 0x10 then
				Fill(0, Size)
			elseif Value == 0x30 then
				EraseSector(Address)
			end
			ResetState()
		end
	end

	const function IsSoftwareIdMode(): boolean
		return SoftwareId
	end

	const function Serialize(WriteValue: (Value: number) -> ())
		WriteValue(Mode)
		WriteValue(Cycle)
		WriteValue(if SoftwareId then 1 else 0)
		WriteValue(if UnlockBypass then 1 else 0)
	end

	const function Deserialize(ReadValue: () -> number)
		Mode = ReadValue()
		Cycle = ReadValue()
		SoftwareId = ReadValue() ~= 0
		UnlockBypass = ReadValue() ~= 0
	end

	return {
		Read = Read,
		Write = Write,
		IsSoftwareIdMode = IsSoftwareIdMode,
		Serialize = Serialize,
		Deserialize = Deserialize,
	}
end

return New
