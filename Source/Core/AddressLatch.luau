--!optimize 2
--!native

--[[
	Register accesses that hit a background fetch halfway. A fetch takes two dots: the first latches the
	address' low byte, the second drives its high bits again and reads. The PPU reads on the first dot (as
	MesenCE does); these functions give what the fetch reads instead when an access falls between the two dots.
	They follow TriCNES and go past MesenCE, which does not have these effects.

	A tile's fetches start on dots 1 (nametable), 3 (attribute), 5 and 7 (pattern planes): Dot below.
]]

const Cartridge = require("./Cartridge")

export type AddressLatch = {
	-- v changed after the first dot of a nametable or attribute fetch: the new v's high bits with the old
	-- address' low byte. Returns the byte read and its address.
	ReadAtNewAddress: (Dot: number, PreviousAddress: number, Address: number) -> (number, number),
	-- A $2007 read on the first dot of a fetch from 256-byte page Page: the latch is open while the bus carries
	-- data, so the low byte becomes the last byte fetched, then the byte read there. Returns the byte read by
	-- both the fetch and $2007, and its address.
	ReadThroughOpenLatch: (Page: number, LastByte: number) -> (number, number),
	-- The attribute byte of v = Address
	ReadAttribute: (Address: number) -> number,
}

const function GetAttributeAddress(Address: number): number
	return 0x23C0 + (Address % 0x1000 - Address % 0x400) + Address // 128 % 8 * 8 + Address // 4 % 8
end

const function NewAddressLatch(Cart: Cartridge.Cart): AddressLatch
	const ReadVram = Cart.DebugReadVram

	const function ReadAtNewAddress(Dot: number, PreviousAddress: number, Address: number): (number, number)
		const High = if Dot == 1 then 0x2000 + Address % 0x1000 else GetAttributeAddress(Address)
		const Low = if Dot == 1 then PreviousAddress else GetAttributeAddress(PreviousAddress)
		const Hybrid = High - High % 0x100 + Low % 0x100

		return ReadVram(Hybrid), Hybrid
	end

	const function ReadThroughOpenLatch(Page: number, LastByte: number): (number, number)
		const Address = Page + ReadVram(Page + LastByte)

		return ReadVram(Address), Address
	end

	const function ReadAttribute(Address: number): number
		return ReadVram(GetAttributeAddress(Address))
	end

	return {
		ReadAtNewAddress = ReadAtNewAddress,
		ReadThroughOpenLatch = ReadThroughOpenLatch,
		ReadAttribute = ReadAttribute,
	}
end

return NewAddressLatch
