-- synthetic
local faction = UnitFactionGroup("player")
if faction == "Alliance" then return end

RXPGuides.RegisterGuide([[
#hardcore
#classic
<< Horde
#name 1-13 Mulgore
#version 1
#group Synthetic Survival (H)
#defaultfor Tauren

step
    .goto 1412/1,-259.85,-2914.28
    .accept 747 >>Take quest 747
step
    >>|cRXP_WARN_Watch for|r |cRXP_ENEMY_Bristleback Quilboars|r |cRXP_WARN_in groups|r
    .complete 747,1
]])
