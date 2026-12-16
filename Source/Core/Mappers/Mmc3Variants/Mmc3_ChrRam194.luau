--!optimize 2

--[[
	Mapper 194: MMC3 with CHR pages $00-$01 in 2 KB of CHR RAM (MesenCE's MMC3_ChrRam(0x00, 0x01, 2)).
]]

const NewMmc3ChrRam = require("./Mmc3_ChrRam")

return NewMmc3ChrRam(0x00, 0x01, 2)
