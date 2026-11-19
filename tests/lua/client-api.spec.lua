-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua

local ns = __addon_ns
local api = ns.ClientApi

describe("ClientApi", function()
  it("is one table the area files fill, each adding its own boot step", function()
    expect(type(api.Protect)).to_equal("function")
    expect(type(api.WorldVector)).to_equal("function")
    expect(type(api.AcceptQuest)).to_equal("function")
    expect(type(api.TalentTabs)).to_equal("function")
    expect(type(api.SetBinding)).to_equal("function")
    local steps = table.concat(ns.Boot.steps, ",")
    expect(steps).to_equal("Core\\Boot.lua,Core\\ClientApi\\Base.lua,Core\\ClientApi\\Map.lua,Core\\ClientApi\\Items.lua,"
      .. "Core\\ClientApi\\Quests.lua,Core\\ClientApi\\Spells.lua,Core\\ClientApi\\Settings.lua,"
      .. "Core\\ClientApi\\Automation.lua,Core\\ClientApi\\Frames.lua")
  end)

  it("Global returns an allowlisted global and nil for any other name, game functions included", function()
    UIParent, TauracleQuestieDB, GameTooltip = { ui = true }, { db = true }, { tip = true }
    CastSpellByName = function() end
    expect(api.Global("UIParent")).to_equal(UIParent)
    expect(api.Global("GameTooltip")).to_equal(GameTooltip)
    expect(api.Global("TauracleQuestieDB")).to_equal(TauracleQuestieDB)
    expect(api.Global("CastSpellByName")).to_be_nil()
    expect(api.Global("SLASH_TAUR1")).to_be_nil()
  end)
end)

describe("Item tooltip hook", function()
  it("hands over the item tooltips the player sees, never a hidden scanning tooltip such as Pawn's", function()
    local postCall
    Enum = { TooltipDataType = { Item = 0 } }
    TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) postCall = fn end }
    local seen = {}
    api.OnItemTooltip(function(tooltip, link) seen[#seen + 1] = tooltip:GetName() .. "=" .. link end)
    local function tip(name) return { GetName = function() return name end, GetItem = function() return "Sword", "[Sword]" end } end
    postCall(tip("PawnPrivateTooltip1"))
    postCall(tip("GameTooltip"))
    postCall(tip("ItemRefTooltip"))
    expect(seen).to_equal({ "GameTooltip=[Sword]", "ItemRefTooltip=[Sword]" })
    Enum, TooltipDataProcessor = nil, nil
  end)
end)
