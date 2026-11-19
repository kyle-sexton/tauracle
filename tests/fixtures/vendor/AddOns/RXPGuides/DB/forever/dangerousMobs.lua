-- synthetic
-- Invented mobs in the shape tools/vendor.mjs reads: pins, a patrol line with a trailing note, a repeated spot, an
-- unresolvable zone and a target-only location.
local _, addon = ...

if addon.game ~= "FOREVER" then return end
local dangerousMobs = {
  ["Alliance"] = {
    ["Elwynn Forest"] = {
      ["Fixture Ogre"] = {
        {
        MinLevel = 11,
        MaxLevel = 12,
        Classification = "Elite",
        Movement = "Idle",
        Notes = "Charge / Stun",
        Location = ".pin Elwynn Forest,25.4,93.8;.pin Elwynn Forest,25.4,93.8;.pin Elwynn Forest,28.6,91.6;.mob Fixture Ogre"
        },
      },
      ["Fixture Murloc"] = {
        {
        MinLevel = 6,
        MaxLevel = 6,
        Classification = "Normal",
        Movement = "Fast Patrol",
        Location = ".line Elwynn Forest,55.45,68.11,55.34,68.95 (fast);.mob Fixture Murloc"
        },
      },
    },
    ["Hellfire Peninsula"] = {
      ["Fixture Fel Orc"] = {
        {
        MinLevel = 60,
        MaxLevel = 61,
        Classification = "Elite",
        Movement = "Idle",
        Notes = "Hits hard",
        Location = ".pin Hellfire Peninsula,10.0,20.0;.mob Fixture Fel Orc"
        },
      },
    },
  },
  ["Horde"] = {
    ["Dun Morogh"] = {
      ["Fixture Yeti"] = {
        {
        MinLevel = 9,
        MaxLevel = 10,
        Classification = "Rare",
        Location = ".unitscan Fixture Yeti;.pin Dun Morogh,40,50"
        },
      },
    },
  },
}

addon.dangerousMobs = dangerousMobs[_G.UnitFactionGroup("player")]
