--!optimize 2

--[[
	The 256-byte X24C02 serial EEPROM, a port of MesenCE's Eeprom24C02: a START is followed by the chip
	address (device code $A0 and a read/write bit), then a word address for writes; bits are sent MSB first.
]]

const BaseEeprom24C0X = require("./BaseEeprom24C0X")

const Idle = BaseEeprom24C0X.Idle
const AddressMode = BaseEeprom24C0X.Address
const ReadMode = BaseEeprom24C0X.Read
const WriteMode = BaseEeprom24C0X.Write
const SendAck = BaseEeprom24C0X.SendAck
const WaitAck = BaseEeprom24C0X.WaitAck
const ChipAddressMode = BaseEeprom24C0X.ChipAddress

const function New(): BaseEeprom24C0X.Eeprom
	const State = BaseEeprom24C0X.NewState(256)
	const RomData = State.RomData

	-- Dest with bit 7 - Counter replaced by Value (while fewer than 8 bits were transferred)
	const function WriteBit(Dest: number, Value: number): number
		if State.Counter < 8 then
			const Bit = bit32.lshift(1, 7 - State.Counter)
			State.Counter += 1
			return bit32.band(Dest, 0xFF - Bit) + Value * Bit
		end
		return Dest
	end

	const function ReadBit()
		if State.Counter < 8 then
			State.Output = if bit32.btest(State.Data, bit32.lshift(1, 7 - State.Counter)) then 1 else 0
			State.Counter += 1
		end
	end

	const function Write(Scl: number, Sda: number)
		const Mode = State.Mode
		if State.PrevScl ~= 0 and Scl ~= 0 and Sda < State.PrevSda then
			-- START: SDA falls while SCL is high
			State.Mode = ChipAddressMode
			State.Counter = 0
			State.Output = 1
		elseif State.PrevScl ~= 0 and Scl ~= 0 and Sda > State.PrevSda then
			-- STOP: SDA rises while SCL is high
			State.Mode = Idle
			State.Output = 1
		elseif Scl > State.PrevScl then
			-- Clock rise
			if Mode == ChipAddressMode then
				State.ChipAddress = WriteBit(State.ChipAddress, Sda)
			elseif Mode == AddressMode then
				State.Address = WriteBit(State.Address, Sda)
			elseif Mode == ReadMode then
				ReadBit()
			elseif Mode == WriteMode then
				State.Data = WriteBit(State.Data, Sda)
			elseif Mode == SendAck then
				State.Output = 0
			elseif Mode == WaitAck then
				if Sda == 0 then
					State.NextMode = ReadMode
					State.Data = buffer.readu8(RomData, State.Address)
				end
			end
		elseif Scl < State.PrevScl then
			-- Clock fall
			if Mode == ChipAddressMode then
				if State.Counter == 8 then
					if bit32.band(State.ChipAddress, 0xA0) == 0xA0 then
						State.Mode = SendAck
						State.Counter = 0
						State.Output = 1
						-- The last chip address bit selects a read (current address read) or a write
						if bit32.btest(State.ChipAddress, 0x01) then
							State.NextMode = ReadMode
							State.Data = buffer.readu8(RomData, State.Address)
						else
							State.NextMode = AddressMode
						end
					else
						-- This chip was not selected
						State.Mode = Idle
						State.Counter = 0
						State.Output = 1
					end
				end
			elseif Mode == AddressMode then
				if State.Counter == 8 then
					State.Counter = 0
					State.Mode = SendAck
					State.NextMode = WriteMode
					State.Output = 1
				end
			elseif Mode == ReadMode then
				if State.Counter == 8 then
					State.Mode = WaitAck
					State.Address = (State.Address + 1) % 0x100
				end
			elseif Mode == WriteMode then
				if State.Counter == 8 then
					State.Counter = 0
					State.Mode = SendAck
					State.NextMode = WriteMode
					buffer.writeu8(RomData, State.Address, State.Data)
					State.Address = (State.Address + 1) % 0x100
				end
			elseif Mode == SendAck or Mode == WaitAck then
				State.Mode = State.NextMode
				State.Counter = 0
				State.Output = 1
			end
		end
		State.PrevScl = Scl
		State.PrevSda = Sda
	end

	return BaseEeprom24C0X.Create(State, Write)
end

return New
