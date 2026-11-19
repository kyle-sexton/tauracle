-- licence: MIT WhatsTraining (Sveng), cut down to the shape tools/vendor.mjs reads
local _, wt = ...
local version = wt.gameVersion == "forever" and "era" or wt.gameVersion

local THUNDER_BLUFF = 1638
local STAVES = 227
local POLEARMS = 200
local ONE_HANDED_AXES = 196

local zones = {
    [THUNDER_BLUFF] = { uiMapId = 1456, iconId = 135765 },
}

local weaponSkills = {
    [ONE_HANDED_AXES] = { classes = { WARRIOR = true } },
    [STAVES] = { classes = { DRUID = true, WARRIOR = version == "tbc" } },
    [POLEARMS] = { classes = { WARRIOR = true }, requiredLevel = 20, costCopper = 10000 },
}

local weaponMasters = {
    [11869] = {
        versions = { era = true, tbc = true },
        faction = "Horde",
        location = { zoneId = THUNDER_BLUFF, x = 40.8, y = 62.6 },
        teaches = { [STAVES] = true, [ONE_HANDED_AXES] = true },
        names = { enUS = "Ansekhwa", deDE = "Ansekhwa" },
    },
}

local presentation = { skillOrder = { ONE_HANDED_AXES, POLEARMS, STAVES }, groupedOnlyMasters = {} }
local locale = wt.locale

wt.WeaponSkills = {}
wt.zoneUiMapIds = {}

for index, id in ipairs(presentation.skillOrder) do
    local skill = weaponSkills[id]
    wt.WeaponSkills[id] = {
        classes = skill.classes,
        level = skill.requiredLevel,
        cost = skill.costCopper,
        orderIndex = index,
        trainers = { Alliance = {}, Horde = {} },
    }
end

for npcId, master in pairs(weaponMasters) do
    if master.versions[version] then
        local location = master.location
        wt.zoneUiMapIds[location.zoneId] = zones[location.zoneId].uiMapId
        local trainer = {
            npc = npcId, name = master.names[locale] or master.names.enUS, faction = master.faction,
            zone = location.zoneId, x = location.x, y = location.y,
            groupedOnly = presentation.groupedOnlyMasters[npcId],
        }
        for skillId in pairs(master.teaches) do
            tinsert(wt.WeaponSkills[skillId].trainers[master.faction], trainer)
        end
    end
end

function wt.buildWeaponTrainerZones() return C_Map.GetAreaInfo(1) end
