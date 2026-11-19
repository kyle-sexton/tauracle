local faction = UnitFactionGroup("player")
if faction == "Alliance" then return end

RXPGuides.RegisterGuide([[
#classic
<< Horde
#name 1-6 Mulgore
#version 1
#group RestedXP Horde 1-22
#defaultfor Tauren
#next 6-12 Mulgore

step << !Tauren
    #completewith next
    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12
    +|cRXP_WARN_You have selected a guide meant for Tauren.|r
step
    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12
    >>Talk to |cRXP_FRIENDLY_Grull Hawkwind|r
    .accept 747 >>Accept The Hunt Begins
    .accept 752 >>Accept A Humble Task << Druid
    .accept 9999 >>Accept An Orc Task << Orc
    .target Grull Hawkwind
step
    #optional
    .isOnQuest 747
    .xp 3+1150 >> Grind to 1150+/1400xp
step
    >>Kill |cRXP_ENEMY_Plainstriders|r. Loot them for their |cRXP_LOOT_Meat|r
    >>|cRXP_WARN_Be careful! Elder Plainstriders hit hard|r
    .complete 747,1 --Plainstrider Meat (7)
    .mob Plainstrider
    .train 5185 >>Train Healing Touch
    .frobnicate 12
step
    #season 2
    .accept 8888 >>Season of Discovery only
step
    .xp <5,1
    .xp >20+500,1
    .turnin 747 >>Turn in The Hunt Begins
    .xp 5 >> Grind to level 5
    .xp 6-400 >> Grind until you are 400xp away from level 6
]])
