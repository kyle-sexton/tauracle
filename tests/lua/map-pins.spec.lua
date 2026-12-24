-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Display/MapPins.lua

local ns = __addon_ns
local api = ns.ClientApi
local drawn, cleared = {}, 0
ns.MapPins.renderer = {
  Clear = function(_, layer)
    cleared = cleared + 1
    drawn = {}
  end,
  Draw = function(_, layer, pin) drawn[#drawn + 1] = pin end,
}

local verified = { sourceId = "QuestieDB", trust = "verified", field = "QuestsOn" }
local unverified = { sourceId = "Other", trust = "unverified", field = "QuestsOn" }

local function withHbd(lib, newFrame, fn)
  local library, createFrame, global = api.Library, api.CreateFrame, api.Global
  api.Library = function() return lib end
  api.CreateFrame = function() return newFrame() end
  api.Global = function() return newFrame() end
  local ok, err = pcall(fn, ns.MapPins.HbdRenderer)
  api.Library, api.CreateFrame, api.Global = library, createFrame, global
  if not ok then error(err, 0) end
end

describe("MapPins", function()
  it("draws one pin per key, so two sources for one spot show once", function()
    ns.MapPins:Replace("quests", {
      {
        key = "quest:2:1438:0.50:0.25",
        point = { uiMapId = 1438, x = 0.5, y = 0.25 },
        label = "30",
        provenance = verified,
      },
      {
        key = "quest:2:1438:0.50:0.25",
        point = { uiMapId = 1438, x = 0.5, y = 0.25 },
        label = "30",
        provenance = unverified,
      },
    })
    expect(#drawn).to_equal(1)
    expect(drawn[1].provenance.sourceId).to_equal("QuestieDB")
  end)

  it("clears the layer before drawing its new pins", function()
    cleared = 0
    ns.MapPins:Replace("quests", {})
    expect(cleared).to_equal(1)
    expect(#drawn).to_equal(0)
  end)

  it("draws two sources for one gathering node as one pin", function()
    ns.MapPins:Replace("gathering", {
      {
        key = "node:1413:0.500:0.250",
        point = { uiMapId = 1413, x = 0.5, y = 0.25 },
        label = "",
        icon = "Ore\\copper",
        provenance = verified,
      },
      {
        key = "node:1413:0.500:0.250",
        point = { uiMapId = 1413, x = 0.5001, y = 0.2501 },
        label = "",
        icon = "Ore\\copper",
        provenance = unverified,
      },
    })
    expect(#drawn).to_equal(1)
  end)

  it("highlights the existing pins whose key starts with the given key, and keeps the mark across a redraw", function()
    local pins = {
      {
        key = "quest:747:1412:0.449:0.771",
        point = { uiMapId = 1412, x = 0.449, y = 0.771 },
        label = "1",
        provenance = verified,
      },
      {
        key = "quest:7470:1412:0.100:0.100",
        point = { uiMapId = 1412, x = 0.1, y = 0.1 },
        label = "1",
        provenance = verified,
      },
    }
    ns.MapPins:Replace("quests", pins)
    expect(ns.MapPins:Highlight("quest:747:")).to_equal(1)
    expect(drawn[1].highlighted).to_equal(true)
    expect(drawn[2].highlighted).to_equal(false)
    ns.MapPins:Replace("quests", pins)
    expect(drawn[1].highlighted).to_equal(true)
    expect(ns.MapPins:Highlight(nil)).to_equal(0)
    expect(drawn[1].highlighted).to_equal(false)
  end)

  it("marks a pin unverified when its source is untrusted", function()
    ns.MapPins:Replace(
      "quests",
      { { key = "a", point = { uiMapId = 1, x = 0, y = 0 }, label = "5", provenance = unverified } }
    )
    expect(drawn[1].unverified).to_equal(true)
  end)
end)

describe("MapPins merge", function()
  local byLayer = {}
  local function track()
    byLayer = {}
    ns.MapPins.renderer = {
      Clear = function(_, layer) byLayer[layer] = {} end,
      Draw = function(_, layer, pin)
        byLayer[layer] = byLayer[layer] or {}
        table.insert(byLayer[layer], pin)
      end,
    }
    ns.MapPins.layers, ns.MapPins.drawn, ns.MapPins.signatures, ns.MapPins.shown = {}, {}, {}, {}
  end

  it("draws a quest and a gathering pin within the merge radius as one quest pin listing both", function()
    track()
    ns.MapPins:Replace("gathering", {
      {
        key = "node:1",
        point = { uiMapId = 1413, x = 0.500, y = 0.500 },
        label = "",
        title = "Copper Vein",
        provenance = verified,
      },
    })
    ns.MapPins:Replace("quests", {
      {
        key = "quest:9:1413",
        point = { uiMapId = 1413, x = 0.504, y = 0.503 },
        label = "12",
        title = "Raptor Hunt",
        provenance = verified,
      },
    })
    expect(#byLayer.quests).to_equal(1)
    expect(#byLayer.gathering).to_equal(0)
    local group = ns.MapPins.Group(byLayer.quests[1])
    expect({ group[1].title, group[2].title }).to_equal({ "Raptor Hunt", "Copper Vein" })
  end)

  it("keeps pins apart beyond the merge radius, and on another map at the same spot", function()
    track()
    ns.MapPins:Replace("gathering", {
      { key = "node:1", point = { uiMapId = 1413, x = 0.500, y = 0.500 }, label = "", provenance = verified },
      { key = "node:2", point = { uiMapId = 1413, x = 0.508, y = 0.500 }, label = "", provenance = verified },
      { key = "node:3", point = { uiMapId = 1412, x = 0.500, y = 0.500 }, label = "", provenance = verified },
    })
    expect(#byLayer.gathering).to_equal(3)
  end)

  it("with the merge switch off keeps nearby pins apart, merging only the very same spot", function()
    track()
    ns.Features = { IsOn = function(_, key) return key ~= "mapPinMerge" end }
    ns.Settings = { Option = function() return { key = "mapPinMerge" } end }
    ns.MapPins:Replace("gathering", {
      { key = "node:1", point = { uiMapId = 1413, x = 0.500, y = 0.500 }, label = "", provenance = verified },
      { key = "node:2", point = { uiMapId = 1413, x = 0.503, y = 0.500 }, label = "", provenance = verified },
      { key = "node:3", point = { uiMapId = 1413, x = 0.500, y = 0.500 }, label = "", provenance = verified },
    })
    ns.Features, ns.Settings = nil, nil
    expect(#byLayer.gathering).to_equal(2)
  end)

  it(
    "puts a turn-in in front of an objective and a quest at one spot, and highlights the group by any of its keys",
    function()
      track()
      ns.MapPins:Replace(
        "objectives",
        { { key = "objective:7:1", point = { uiMapId = 1, x = 0.2, y = 0.2 }, label = "", provenance = verified } }
      )
      ns.MapPins:Replace(
        "quests",
        { { key = "quest:8:1", point = { uiMapId = 1, x = 0.201, y = 0.2 }, label = "3", provenance = verified } }
      )
      ns.MapPins:Replace(
        "turnins",
        { { key = "turnin:7:1", point = { uiMapId = 1, x = 0.2, y = 0.201 }, label = "", provenance = verified } }
      )
      expect(#byLayer.turnins).to_equal(1)
      expect(#byLayer.quests).to_equal(0)
      expect(#byLayer.objectives).to_equal(0)
      expect(#ns.MapPins.Group(byLayer.turnins[1])).to_equal(3)
      expect(ns.MapPins:Highlight("quest:8:")).to_equal(1)
      expect(byLayer.turnins[1].highlighted).to_equal(true)
    end
  )
end)

describe("MapPins minimap", function()
  it("shows a minimap pin beyond 70 yards and within 400, as GatherLite does", function()
    local visible = ns.MapPins.MinimapVisible
    expect({
      visible(69, 70, 400),
      visible(70, 70, 400),
      visible(71, 70, 400),
      visible(400, 70, 400),
      visible(401, 70, 400),
      visible(nil, 70, 400),
    }).to_equal({ false, false, true, true, false, false })
    expect({ visible(71), visible(399), visible(500) }).to_equal({ true, true, false })
  end)

  it(
    "shows only the minimap pins in range, tells the layer's listeners the count, and hides a pin the player walked up to",
    function()
      local shown, counts = {}, {}
      ns.MapPins.renderer = {
        Clear = function() end,
        Draw = function() end,
        SetMinimap = function(_, layer, pin, on) shown[pin.key] = on or nil end,
      }
      ns.MapPins.layers, ns.MapPins.drawn, ns.MapPins.signatures, ns.MapPins.shown, ns.MapPins.minimapCounts =
        {}, {}, {}, {}, nil
      ns.MapPins:OnMinimapCount("gathering", function(n) counts[#counts + 1] = n end)
      local yards = { ["node:near"] = 30, ["node:mid"] = 150, ["node:far"] = 900, ["node:world"] = 150 }
      local function pin(key, x, minimap)
        return {
          key = key,
          point = { uiMapId = 1413, x = x, y = 0.5 },
          label = "",
          minimap = minimap,
          provenance = verified,
        }
      end
      ns.MapPins:Replace("gathering", {
        pin("node:near", 0.1, true),
        pin("node:mid", 0.2, true),
        pin("node:far", 0.3, true),
        pin("node:world", 0.4, false),
      })
      local by = {}
      for _, p in ipairs(ns.MapPins.drawn.gathering) do
        by[p.point.x] = p.key
      end
      ns.MapPins:UpdateMinimap(function(point) return yards[by[point.x]] end)
      expect(shown).to_equal({ ["node:mid"] = true })
      expect(ns.MapPins:MinimapCount("gathering")).to_equal(1)
      yards["node:mid"] = 50
      ns.MapPins:UpdateMinimap(function(point) return yards[by[point.x]] end)
      expect(shown).to_equal({})
      expect(counts[#counts]).to_equal(0)
    end
  )

  it("puts world-map pins on their own zone map only and minimap pins without edge floating", function()
    local added = {}
    local frame = {}
    setmetatable(frame, {
      __index = function()
        return function() return frame end
      end,
    })
    local fakeLib = {
      AddWorldMapIconMap = function(_, _, _, uiMapId, x, y, flag) added[#added + 1] = { "world", uiMapId, flag } end,
      AddMinimapIconMap = function(_, _, _, uiMapId, x, y, parent, float)
        added[#added + 1] = { "minimap", uiMapId, parent, float }
      end,
      RemoveWorldMapIcon = function() end,
      RemoveMinimapIcon = function() end,
    }
    local p = { key = "node:x", point = { uiMapId = 1413, x = 0.5, y = 0.5 }, label = "", provenance = verified }
    withHbd(fakeLib, function() return frame end, function(renderer)
      renderer:Draw("gathering", p)
      renderer:SetMinimap("gathering", p, true)
    end)
    expect(added).to_equal({ { "world", 1413, 0 }, { "minimap", 1413, false, false } })
  end)

  it("puts a pin that spreads on every zone map holding its spot and on the continent, by its world point", function()
    local added = {}
    local frame = {}
    setmetatable(frame, {
      __index = function()
        return function() return frame end
      end,
    })
    local fakeLib = {
      AddWorldMapIconMap = function(_, _, _, uiMapId, x, y, flag) added[#added + 1] = { "map", uiMapId, flag } end,
      AddWorldMapIconWorld = function(_, _, _, inst, x, y, flag) added[#added + 1] = { "world", inst, x, y, flag } end,
      AddMinimapIconMap = function() end,
      RemoveWorldMapIcon = function() end,
      RemoveMinimapIcon = function() end,
    }
    local toWorld = api.MapToWorld
    api.MapToWorld = function(uiMapId, x, y)
      if uiMapId == 1456 then return x * 1000, y * 1000, 1 end
    end
    withHbd(fakeLib, function() return frame end, function(renderer)
      renderer:Draw("route", {
        key = "route:1",
        point = { uiMapId = 1456, x = 0.771, y = 0.27 },
        label = "",
        spread = true,
        provenance = verified,
      })
      renderer:Draw(
        "route",
        { key = "route:2", point = { uiMapId = 9, x = 0.5, y = 0.5 }, label = "", spread = true, provenance = verified }
      )
    end)
    api.MapToWorld = toWorld
    expect(added).to_equal({ { "world", 1, 771, 270, 2 }, { "map", 9, 2 } })
  end)
end)

describe("MapPins dots and merged tooltips", function()
  local function fake()
    local f = { calls = {} }
    return setmetatable(f, {
      __index = function(t, name)
        return function(_, ...)
          t.calls[name] = { ... }
          if name == "CreateTexture" or name == "CreateFontString" or name == "CreateMaskTexture" then return fake() end
          return nil
        end
      end,
    })
  end
  local noop = function() end
  local noLib =
    { AddWorldMapIconMap = noop, AddMinimapIconMap = noop, RemoveWorldMapIcon = noop, RemoveMinimapIcon = noop }
  local function withDots(fn)
    withHbd(noLib, fake, function(r)
      r.frames, r.used, r.minimap = {}, {}, {}
      fn(r)
    end)
  end

  it(
    "draws a dot pin 10 px on the world map and 8 on the minimap in its color, and a reused frame as a full-size white icon again",
    function()
      withDots(function(r)
        local dot = {
          key = "objective:1",
          point = { uiMapId = 1413, x = 0.5, y = 0.5 },
          label = "",
          dot = { 0.2, 0.5, 1 },
          provenance = verified,
        }
        r:Draw("objectives", dot)
        r:SetMinimap("objectives", dot, true)
        local world, minimap = r.used.objectives[1], r.minimap.objectives[dot]
        local sizes = { world.calls.SetSize, minimap.calls.SetSize }
        local look = {
          world.dot.calls.SetColorTexture,
          world.dot.calls.SetShown[1],
          world.icon.calls.SetShown[1],
          world.ring.calls.SetShown[1],
        }
        local mask = world.dot.calls.AddMaskTexture and world.dot.calls.AddMaskTexture[1]
        r:Clear("objectives")
        r:Draw(
          "quests",
          { key = "quest:1", point = { uiMapId = 1413, x = 0.5, y = 0.5 }, label = "5", provenance = verified }
        )
        local reused = r.used.quests[1]
        expect(sizes).to_equal({ { 10, 10 }, { 8, 8 } })
        expect(look).to_equal({ { 0.2, 0.5, 1 }, true, false, true })
        expect(mask ~= nil and mask.calls.SetTexture).to_equal({
          "Interface\\CharacterFrame\\TempPortraitAlphaMask",
          "CLAMPTOBLACKADDITIVE",
          "CLAMPTOBLACKADDITIVE",
        })
        expect(reused == world or reused == minimap).to_equal(true)
        expect(reused.calls.SetSize).to_equal({ 16, 16 })
        expect(reused.icon.calls.SetTexture).to_equal({ "Interface\\GossipFrame\\AvailableQuestIcon" })
        expect(reused.icon.calls.SetVertexColor).to_equal({ 1, 1, 1 })
        expect({ reused.icon.calls.SetShown, reused.dot.calls.SetShown, reused.ring.calls.SetShown }).to_equal({
          { true },
          { false },
          { false },
        })
      end)
    end
  )

  it("counts a layer's world-map pin frames that show on the open map, not its minimap ones", function()
    withDots(function(r)
      local renderer = ns.MapPins.renderer
      ns.MapPins.renderer = r
      for i = 1, 3 do
        local p = {
          key = "objective:" .. i,
          point = { uiMapId = 1413, x = 0.5, y = 0.5 },
          label = "",
          dot = { 1, 1, 1 },
          provenance = verified,
        }
        r:Draw("objectives", p)
        r:SetMinimap("objectives", p, true)
      end
      r.used.objectives[1].IsVisible = function() return true end
      r.used.objectives[3].IsVisible = function() return true end
      for _, frame in pairs(r.minimap.objectives) do
        frame.IsVisible = function() return true end
      end
      local counts = { ns.MapPins:Shown("objectives"), ns.MapPins:Shown("quests") }
      ns.MapPins.renderer = renderer
      expect(counts).to_equal({ 2, 0 })
    end)
  end)

  it(
    "draws a dimmed dot the size of a full one, in its own color at 0.6 alpha with its rim, and a reused frame opaque again",
    function()
      withDots(function(r)
        r:Draw("objectives", {
          key = "objective:2",
          point = { uiMapId = 1413, x = 0.5, y = 0.5 },
          label = "",
          dot = { 0.2, 0.5, 1 },
          dim = true,
          provenance = verified,
        })
        local dimmed = r.used.objectives[1]
        local look = {
          dimmed.calls.SetSize,
          dimmed.calls.SetAlpha,
          dimmed.dot.calls.SetColorTexture,
          dimmed.ring.calls.SetShown[1],
        }
        r:Clear("objectives")
        r:Draw("objectives", {
          key = "objective:3",
          point = { uiMapId = 1413, x = 0.5, y = 0.5 },
          label = "",
          dot = { 0.2, 0.5, 1 },
          provenance = verified,
        })
        local full = r.used.objectives[1]
        expect(look).to_equal({ { 10, 10 }, { 0.6 }, { 0.2, 0.5, 1 }, true })
        expect(full == dimmed).to_equal(true)
        expect({ full.calls.SetSize, full.calls.SetAlpha }).to_equal({ { 10, 10 }, { 1 } })
      end)
    end
  )

  it(
    "collapses repeated objective lines in a merged tooltip and keeps other pins' lines and sources as they were",
    function()
      local function objective(quest, text)
        return {
          key = "objective:" .. text,
          lines = { { quest }, { text, 1, 1, 1 } },
          collapse = true,
          noSource = true,
          provenance = verified,
        }
      end
      local giver = { key = "quest:9", label = "12", title = "Raptor Hunt", provenance = verified }
      local lines = ns.MapPins.TooltipLines({
        objective("Weapons of Choice", "Collect Razormane Backstabber"),
        giver,
        objective("Weapons of Choice", "Collect Razormane Backstabber"),
        objective("Weapons of Choice", "Collect Razormane Backstabber"),
        objective("Weapons of Choice", "Collect Razormane Wand"),
        objective("Raptor Pelts", "Kill Sunscale Raptor x6"),
        objective("Raptor Pelts", "Kill Sunscale Raptor x6"),
      })
      expect(lines).to_equal({
        { "Weapons of Choice" },
        { "Collect Razormane Backstabber (3 spots)", 1, 1, 1 },
        { "Collect Razormane Wand", 1, 1, 1 },
        { " " },
        { "Raptor Hunt" },
        { "Level 12", 1, 1, 1 },
        { " " },
        { "Raptor Pelts" },
        { "Kill Sunscale Raptor x6 (2 spots)", 1, 1, 1 },
      })
    end
  )

  it("shows a line marked once a single time in a merged tooltip, with no count", function()
    local function pin(n)
      return {
        key = "objective:" .. n,
        collapse = true,
        noSource = true,
        provenance = verified,
        lines = {
          { "Gann's Reclamation" },
          { "Collect Khazgorm's Journal", 1, 1, 1 },
          { "drops from Prospector Khazgorm", 0.7, 0.7, 0.7, once = true },
        },
      }
    end
    expect(ns.MapPins.TooltipLines({ pin(1), pin(2), pin(3) })).to_equal({
      { "Gann's Reclamation" },
      { "Collect Khazgorm's Journal (3 spots)", 1, 1, 1 },
      { "drops from Prospector Khazgorm", 0.7, 0.7, 0.7, once = true },
    })
  end)

  it("lists merged pins that read the same once, with how many, and different ones one after another", function()
    local gather = { sourceId = "GatherLite", trust = "verified" }
    local function node(n, title, p)
      return {
        key = "node:" .. n,
        label = "",
        provenance = p,
        lines = { { title }, { "Requires Herbalism (1)", 1, 1, 1 } },
      }
    end
    expect(ns.MapPins.TooltipLines({
      node(1, "Silverleaf", gather),
      node(2, "Silverleaf", gather),
      node(3, "Peacebloom", gather),
      node(4, "Silverleaf", verified),
    })).to_equal({
      { "Silverleaf (3)" },
      { "Requires Herbalism (1)", 1, 1, 1 },
      { " " },
      { "Peacebloom" },
      { "Requires Herbalism (1)", 1, 1, 1 },
    })
  end)
end)
