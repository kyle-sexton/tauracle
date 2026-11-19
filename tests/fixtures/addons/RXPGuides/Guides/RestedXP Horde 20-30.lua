-- synthetic
local faction = UnitFactionGroup("player")
if faction == "Alliance" then return end

RXPGuides.RegisterGuide([[
#tbc
#wotlk
<< Horde
#name 20-23 Stonetalon
#version 1
#group Synthetic Horde 1-30
#next 23-27 Paid Guide

step
    .goto 1412/1,-259.85,-2914.28--c:Mulgore,44.92,77.12
    .accept 747 >>A quest the Forever dump has
    .accept 6001 >>A quest only TBC has
step
    .turnin 6002 >>Another quest only TBC has
step
    .goto Silvermoon City,50.0,50.0
    .accept 747 >>A step in a zone Forever lacks
step
    .emote SALUTE,Grull Hawkwind >>Salute the guard
]])

RXPGuides.RegisterGuide([[
#tbc
<< Horde
#name 23-30 Hillsbrad
#version 1
#group Synthetic Horde 1-30
#next Synthetic Horde 30-45\30-33 Arathi

step
    .turnin 747 >>Hand in quest 747
]])

RXPGuides.RegisterGuide([[
#tbc
<< Horde
#name 24-27 Hillsbrad JJ
#version 1
#group Synthetic Horde 1-30
#next 27-30 Paid Guide JJ

step
    .turnin 747 >>An alternative chain
]])
