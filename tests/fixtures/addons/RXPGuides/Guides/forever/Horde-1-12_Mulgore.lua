-- synthetic
local faction = UnitFactionGroup("player")
if faction == "Alliance" then return end

RXPGuides.RegisterGuide([[
#classic
<< Horde
#name 1-6 Mulgore
#version 1
#group Synthetic Horde 1-22
#defaultfor Tauren
#next 6-12 Mulgore

step << !Tauren
    #completewith next
    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12
    +|cRXP_WARN_This route is written for Tauren.|r
step
    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12
    >>Speak with |cRXP_FRIENDLY_Grull Hawkwind|r
    .accept 747 >>Take quest 747
    .accept 752 >>Take quest 752 << Druid
    .accept 9999 >>Take quest 9999 << Orc
    .target Grull Hawkwind
step
    #optional
    .isOnQuest 747
    .xp 3+1150 >> Level up to 1150 of 1400 xp
step
    >>Hunt |cRXP_ENEMY_Plainstriders|r for |cRXP_LOOT_Meat|r
    >>|cRXP_WARN_Old striders bite harder|r
    .complete 747,1 --objective 1
    .mob Plainstrider
    .train 5185 >>Learn spell 5185
    .frobnicate 12
step
    #season 2
    .accept 8888 >>A step for another season
step
    .xp <5,1
    .xp >20+500,1
    .turnin 747 >>Hand in quest 747
    .xp 5 >> Reach level 5
    .xp 6-400 >> Stop 400 xp short of level 6
]])
