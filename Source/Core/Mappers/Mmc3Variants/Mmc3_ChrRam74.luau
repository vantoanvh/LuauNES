--!optimize 2

--[[
	Mapper 74: MMC3 with CHR pages $08-$09 in 2 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x08, 0x09, 2)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x08, 0x09, 2)
