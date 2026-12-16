--!optimize 2
--!native

--[[
	Mapper 165, a port of MesenCE's MMC3_165: MMC3 PRG with 4 KB CHR banks chosen by MMC2-style latches
	($xFD0/$xFE8 fetches), CHR page 0 being 4 KB of CHR RAM. The latches replace the MMC3 VRAM hook, so
	the IRQ counter is never clocked.
]]

const Cartridge = require("@Core/Cartridge")
const RomLoader = require("@Core/RomLoader")
const Mmc3 = require("@Core/Mappers/Nintendo/Mmc3")

const function Configure(Info: RomLoader.RomInfo): Cartridge.Config
	const Config = Mmc3.Configure(Info)
	Config.ChrPageSize = 0x1000
	Config.ChrRamSize = 0x1000
	Config.ChrRamPageSize = 0x1000
	Config.VramHookA12Only = false
	return Config
end

const function Create(Cart: Cartridge.Cart): Cartridge.Hooks
	const Core = Mmc3.NewCore(Cart)
	const Registers = Core.State.Registers
	const BaseSerialize = Core.Serialize
	const BaseDeserialize = Core.Deserialize

	local ChrLatch0 = false
	local ChrLatch1 = false
	local NeedUpdate = false

	function Core.UpdateChrMapping()
		const Page0 = Registers[if ChrLatch0 then 1 else 0]
		if Page0 == 0 then
			Cart.SelectChrPage(0, 0, Cartridge.ChrRam)
		else
			Cart.SelectChrPage(0, bit32.rshift(Page0, 2), Cartridge.ChrRom)
		end

		const Page1 = Registers[if ChrLatch1 then 4 else 2]
		if Page1 == 0 then
			Cart.SelectChrPage(1, 0, Cartridge.ChrRam)
		else
			Cart.SelectChrPage(1, bit32.rshift(Page1, 2), Cartridge.ChrRom)
		end

		NeedUpdate = false
	end

	-- The latch takes effect from the next address change
	function Core.VramAddressChange(Address: number)
		if NeedUpdate then
			Core.UpdateChrMapping()
		end

		const LatchAddress = bit32.band(Address, 0x2FF8)
		if LatchAddress == 0x0FD0 or LatchAddress == 0x0FE8 then
			if bit32.btest(Address, 0x1000) then
				ChrLatch1 = bit32.btest(Address, 0x08)
			else
				ChrLatch0 = bit32.btest(Address, 0x08)
			end
			NeedUpdate = true
		end
	end

	function Core.GetDotsUntilIrq(): number
		return math.huge
	end

	function Core.Serialize(Write: (Value: number) -> ())
		BaseSerialize(Write)
		Write(if ChrLatch0 then 1 else 0)
		Write(if ChrLatch1 then 1 else 0)
		Write(if NeedUpdate then 1 else 0)
	end

	function Core.Deserialize(Read: () -> number)
		BaseDeserialize(Read)
		ChrLatch0 = Read() ~= 0
		ChrLatch1 = Read() ~= 0
		NeedUpdate = Read() ~= 0
	end

	return Core.CreateHooks()
end

return {
	Configure = Configure,
	Create = Create,
}
