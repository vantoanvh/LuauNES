--!optimize 2

--[[
	The 128-byte X24C01 serial EEPROM, a port of MesenCE's Eeprom24C01: a START is followed by a 7-bit
	word address and a read/write bit; bits are sent LSB first.
]]

const BaseEeprom24C0X = require("./BaseEeprom24C0X")

const Idle = BaseEeprom24C0X.Idle
const AddressMode = BaseEeprom24C0X.Address
const ReadMode = BaseEeprom24C0X.Read
const WriteMode = BaseEeprom24C0X.Write
const SendAck = BaseEeprom24C0X.SendAck
const WaitAck = BaseEeprom24C0X.WaitAck

const function New(): BaseEeprom24C0X.Eeprom
	const State = BaseEeprom24C0X.NewState(128)
	const RomData = State.RomData

	-- Dest with bit Counter replaced by Value (while fewer than 8 bits were transferred)
	const function WriteBit(Dest: number, Value: number): number
		if State.Counter < 8 then
			const Bit = bit32.lshift(1, State.Counter)
			State.Counter += 1
			return bit32.band(Dest, 0xFF - Bit) + Value * Bit
		end
		return Dest
	end

	const function ReadBit()
		if State.Counter < 8 then
			State.Output = if bit32.btest(State.Data, bit32.lshift(1, State.Counter)) then 1 else 0
			State.Counter += 1
		end
	end

	const function Write(Scl: number, Sda: number)
		const Mode = State.Mode
		if State.PrevScl ~= 0 and Scl ~= 0 and Sda < State.PrevSda then
			-- START: SDA falls while SCL is high
			State.Mode = AddressMode
			State.Address = 0
			State.Counter = 0
			State.Output = 1
		elseif State.PrevScl ~= 0 and Scl ~= 0 and Sda > State.PrevSda then
			-- STOP: SDA rises while SCL is high
			State.Mode = Idle
			State.Output = 1
		elseif Scl > State.PrevScl then
			-- Clock rise
			if Mode == AddressMode then
				if State.Counter < 7 then
					State.Address = WriteBit(State.Address, Sda)
				elseif State.Counter == 7 then
					-- The 8th bit selects read or write
					State.Counter = 8
					if Sda ~= 0 then
						State.NextMode = ReadMode
						State.Data = buffer.readu8(RomData, State.Address % 0x80)
					else
						State.NextMode = WriteMode
					end
				end
			elseif Mode == SendAck then
				State.Output = 0
			elseif Mode == ReadMode then
				ReadBit()
			elseif Mode == WriteMode then
				State.Data = WriteBit(State.Data, Sda)
			elseif Mode == WaitAck then
				if Sda == 0 then
					State.NextMode = Idle
				end
			end
		elseif Scl < State.PrevScl then
			-- Clock fall
			if Mode == AddressMode then
				if State.Counter == 8 then
					State.Mode = SendAck
					State.Output = 1
				end
			elseif Mode == SendAck then
				State.Mode = State.NextMode
				State.Counter = 0
				State.Output = 1
			elseif Mode == ReadMode then
				if State.Counter == 8 then
					State.Mode = WaitAck
					State.Address = (State.Address + 1) % 0x80
				end
			elseif Mode == WriteMode then
				if State.Counter == 8 then
					State.Mode = SendAck
					State.NextMode = Idle
					buffer.writeu8(RomData, State.Address % 0x80, State.Data)
					State.Address = (State.Address + 1) % 0x80
				end
			end
		end
		State.PrevScl = Scl
		State.PrevSda = Sda
	end

	return BaseEeprom24C0X.Create(State, Write)
end

return New
