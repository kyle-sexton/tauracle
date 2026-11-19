local faction = UnitFactionGroup("player")
if faction == "Alliance" then return end

RXPGuides.RegisterGuide([[
#hardcore
#classic
<< Horde
#name 1-13 Mulgore
#version 1
#group RestedXP Survival Guide (H)
#defaultfor Tauren

step
    .goto 1412/1,-259.85,-2914.28
    .accept 747 >>Accept The Hunt Begins
step
    >>|cRXP_WARN_Be careful of|r |cRXP_ENEMY_Bristleback Quilboars|r |cRXP_WARN_in packs|r
    .complete 747,1
]])
