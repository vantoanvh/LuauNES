--!optimize 2

--[[
	Mapper 195: MMC3 with CHR pages $00-$03 in 4 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x00, 0x03, 4)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x00, 0x03, 4)
