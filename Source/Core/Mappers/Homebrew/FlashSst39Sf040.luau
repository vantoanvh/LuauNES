--!optimize 2
--!native

--[[
	SST39SF040 flash chip, a port of MesenCE's FlashSST39SF040 (used by UNROM 512 and Cheapocabra/GTROM):
	the unlock command sequences for byte programming, 4 KB sector and chip erase, and software ID mode,
	acting on a region of Cart.Memory (the PRG ROM).
]]

const WaitingForCommand = 0
const WriteMode = 1
const EraseMode = 2

export type Flash = {
	-- The software ID byte, or -1 outside software ID mode (the memory is read instead)
	Read: (Address: number) -> number,
	Write: (Address: number, Value: number) -> (),
	IsSoftwareIdMode: () -> boolean,
	Serialize: (Write: (Value: number) -> ()) -> (),
	Deserialize: (Read: () -> number) -> (),
}

const function New(Memory: buffer, Base: number, Size: number): Flash
	local Mode = WaitingForCommand
	local Cycle = 0
	local SoftwareId = false

	const function ResetState()
		Mode = WaitingForCommand
		Cycle = 0
	end

	const function Read(Address: number): number
		if SoftwareId then
			const Offset = Address % 0x200
			if Offset == 0x00 then
				return 0xBF
			elseif Offset == 0x01 then
				return 0xB7
			end
			return 0xFF
		end
		return -1
	end

	const function Write(Address: number, Value: number)
		const Command = Address % 0x8000
		if Mode == WaitingForCommand then
			if Cycle == 0 then
				if Command == 0x5555 and Value == 0xAA then
					-- 1st write, $5555 = $AA
					Cycle += 1
				elseif Value == 0xF0 then
					-- Software ID exit
					ResetState()
					SoftwareId = false
				end
			elseif Cycle == 1 and Command == 0x2AAA and Value == 0x55 then
				-- 2nd write, $2AAA = $55
				Cycle += 1
			elseif Cycle == 2 and Command == 0x5555 then
				-- 3rd write, the command type
				Cycle += 1
				if Value == 0x80 then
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
			-- Programming can only clear bits
			if Address < Size then
				buffer.writeu8(Memory, Base + Address, bit32.band(buffer.readu8(Memory, Base + Address), Value))
			end
			ResetState()
		elseif Mode == EraseMode then
			if Cycle == 3 then
				-- 4th erase write, $5555 = $AA
				if Command == 0x5555 and Value == 0xAA then
					Cycle += 1
				else
					ResetState()
				end
			elseif Cycle == 4 then
				-- 5th erase write, $2AAA = $55
				if Command == 0x2AAA and Value == 0x55 then
					Cycle += 1
				else
					ResetState()
				end
			elseif Cycle == 5 then
				if Command == 0x5555 and Value == 0x10 then
					-- Chip erase
					buffer.fill(Memory, Base, 0xFF, Size)
				elseif Value == 0x30 then
					-- Sector erase
					const Offset = bit32.band(Address, 0x7F000)
					if Offset + 0x1000 <= Size then
						buffer.fill(Memory, Base + Offset, 0xFF, 0x1000)
					end
				end
				ResetState()
			end
		end
	end

	const function IsSoftwareIdMode(): boolean
		return SoftwareId
	end

	const function Serialize(WriteValue: (Value: number) -> ())
		WriteValue(Mode)
		WriteValue(Cycle)
		WriteValue(if SoftwareId then 1 else 0)
	end

	const function Deserialize(ReadValue: () -> number)
		Mode = ReadValue()
		Cycle = ReadValue()
		SoftwareId = ReadValue() ~= 0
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
