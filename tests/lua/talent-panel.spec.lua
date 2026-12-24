-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Items.lua
-- loads: addon/Tauracle/Core/ClientApi/Quests.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Automation.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/ClientApi/Survival.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Features/Gear/Options.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Features/Talents/Options.lua
-- loads: addon/Tauracle/Features/Gathering/Options.lua
-- loads: addon/Tauracle/Features/Route/Options.lua
-- loads: addon/Tauracle/Features/Automation/Options.lua
-- loads: addon/Tauracle/Features/Settings/Options.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Features/Talents/Service.lua
-- loads: addon/Tauracle/Features/Talents/Panel.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end

local watchers, tickers, named = {}, {}, {}
local function fake(name)
  local f = { name = name, shown = false, scripts = {}, hooks = {}, events = {} }
  function f:SetScript(script, fn) self.scripts[script] = fn end
  function f:HookScript(script, fn)
    self.hooks[script] = self.hooks[script] or {}
    table.insert(self.hooks[script], fn)
  end
  local function fire(self, script)
    if self.scripts[script] then self.scripts[script](self) end
    for _, fn in ipairs(self.hooks[script] or {}) do
      fn(self)
    end
  end
  function f:Show()
    self.shown = true
    fire(self, "OnShow")
  end
  function f:Hide()
    self.shown = false
    fire(self, "OnHide")
  end
  function f:IsShown() return self.shown end
  function f:SetShown(on)
    if on then
      self:Show()
    else
      self:Hide()
    end
  end
  function f:SetText(text) self.text = text end
  function f:CreateFontString() return fake() end
  function f:RegisterEvent(event)
    self.events[event] = true
    if event == "ADDON_LOADED" then watchers[#watchers + 1] = self end
  end
  function f:UnregisterAllEvents() self.events = {} end
  return setmetatable(f, {
    __index = function(_, key)
      if key:match("^%u") then
        return function() end
      end
    end,
  })
end
ns.TestGlobals.CreateFrame = function(_, name)
  local f = fake(name)
  if name then named[name] = f end
  return f
end
ns.TestGlobals.C_Timer = {
  After = function(_, fn) fn() end,
  NewTicker = function(_, fn)
    local t = { fn = fn }
    function t:Cancel() self.cancelled = true end
    tickers[#tickers + 1] = t
    return t
  end,
}
local loaded = {}
ns.TestGlobals.C_AddOns = { IsAddOnLoaded = function(name) return loaded[name] == true end }
ns.TestGlobals.InCombatLockdown = function() return false end
ns.TestGlobals.UnitIsDeadOrGhost = function() return false end
ns.TestGlobals.IsControlKeyDown = function() return false end
ns.TestGlobals.UIParent = fake("UIParent")
local function addonLoaded()
  for _, w in ipairs(watchers) do
    if w.events.ADDON_LOADED then w.scripts.OnEvent(w, "ADDON_LOADED") end
  end
end
local function live(list)
  local n = 0
  for _, t in ipairs(list) do
    if not t.cancelled then n = n + 1 end
  end
  return n
end

local ranks, unspent, committed = { Ferocity = 1 }, 1, {}
api.TalentRanks = function() return ranks end
api.UnspentTalentPoints = function() return unspent end
api.TalentNode = function(name) return { nodeId = name, canPurchase = true } end
api.StageTalent = function(node)
  committed[#committed + 1] = node.nodeId
  return true
end
api.CommitTalents = function()
  for _, name in ipairs(committed) do
    ranks[name] = (ranks[name] or 0) + 1
  end
  unspent = 0
  return true
end
ns.Notices = { Say = function() end }
ns.Facade:Register("Training", { Notify = function() end })
ns.Plan:Use({
  sourcePriority = {},
  talentBuild = {
    { level = 10, talent = "Ferocity", tree = "Feral Combat", rank = 1 },
    { level = 11, talent = "Ferocity", tree = "Feral Combat", rank = 2 },
  },
})
TauracleJournal = nil
ns.Journal:Init()
local function lastSpend()
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == "talent-spend" then return e end
  end
end

describe("Talent plan panel with no other addon loaded", function()
  local spellsFrame = fake("PlayerSpellsFrame")
  it("hooks the game's talent window once its addon loads, and looks for no addon's window each second", function()
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, true)
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD", false, false)
    expect(live(tickers)).to_equal(0)
    expect(named.TauracleTalentPlan).to_be_nil()
    ns.TestGlobals.PlayerSpellsFrame = spellsFrame
    addonLoaded()
    expect(#spellsFrame.hooks.OnShow).to_equal(1)
  end)

  it("shows the plan and the Spend button beside it when it opens, and hides with it", function()
    spellsFrame:Show()
    local panel = named.TauracleTalentPlan
    expect(panel.shown).to_equal(true)
    expect(panel.spend.text).to_equal("Spend 1 point: Ferocity 2")
    expect(panel.spend.shown).to_equal(true)
    spellsFrame:Hide()
    expect(panel.shown).to_equal(false)
  end)

  it("the Spend button spends the plan's point and journals the attempt", function()
    spellsFrame:Show()
    named.TauracleTalentPlan.spend.scripts.OnClick()
    expect(ranks.Ferocity).to_equal(2)
    local e = lastSpend()
    expect(e.subject).to_equal("click")
    expect(e.data.points).to_equal(1)
    expect(e.data.names).to_equal("Ferocity 2")
    expect(e.data.result).to_equal("spent")
    expect(named.TauracleTalentPlan.spend.shown).to_equal(false)
    spellsFrame:Hide()
  end)
end)

describe("An addon's talent window, built the first time it opens", function()
  it(
    "is found by the check each second while its addon is loaded, and the handler runs as it is already shown",
    function()
      loaded.EUIStandaloneForeverEssentials = true
      local seen = {}
      api.OnTalentFrameShow(function(frame) seen[#seen + 1] = frame.name end)
      local ticker = tickers[#tickers]
      expect(ticker.cancelled).to_be_nil()
      local talentWindow = fake("EUI_ClassicTalents")
      talentWindow.shown = true
      ns.TestGlobals.EUI_ClassicTalents = talentWindow
      ticker.fn()
      expect(seen).to_equal({ "EUI_ClassicTalents" })
      expect(ticker.cancelled).to_equal(true)
      talentWindow:Hide()
      talentWindow:Show()
      expect(seen[2]).to_equal("EUI_ClassicTalents")
    end
  )
end)

describe("The talent notice at a level-up", function()
  local said, later = {}, {}
  local say, after = ns.Notices.Say, api.After
  local function levelUp(arrives)
    said, later, unspent = {}, {}, 0
    ranks = { Ferocity = 1 }
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 11)
    arrives()
    ns.Events:Dispatch("TRAIT_TREE_CURRENCY_INFO_UPDATED", 1)
    for _, fn in ipairs(later) do
      fn()
    end
    ns.Events:Dispatch("TRAIT_TREE_CURRENCY_INFO_UPDATED", 1)
    return #said
  end

  it("names the next talent once, however late after the level-up the point arrives", function()
    ns.Notices.Say = function(_, text) said[#said + 1] = text end
    api.After = function(_, fn) later[#later + 1] = fn end
    expect(levelUp(function() unspent = 1 end)).to_equal(1)
    expect(string.match(said[1], "^Tauracle: next talent point: Ferocity 2 %(Feral Combat%)") ~= nil).to_equal(true)
    expect(levelUp(function()
      later[#later + 1] = function() unspent = 1 end
    end)).to_equal(1)
    expect(levelUp(function() end)).to_equal(0)
    unspent = 1
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    ns.Events:Dispatch("TRAIT_TREE_CURRENCY_INFO_UPDATED", 1)
    expect(#said).to_equal(1)
    ns.Notices.Say, api.After, unspent = say, after, 0
  end)
end)

describe("The Spend button in the Tauracle window", function()
  it("is in the Training tab's talent plan and in the Now tab while One click has points to spend", function()
    ranks, unspent, committed = { Ferocity = 1 }, 1, {}
    local action = Tauracle.Talents:SpendAction()
    local training = ns.WindowModels.Training({}, Tauracle.Talents:PlanLines(8), unspent, action)
    expect(training[1].title).to_equal("Talent plan")
    expect(training[1].actions[1].label).to_equal("Spend 1 point: Ferocity 2")
    local now
    ns.Facade:Register("Window", {
      Extend = function(_, tab, fn)
        if tab == "now" then now = fn end
      end,
    })
    ns.Events:Dispatch("PLAYER_LOGIN")
    local sections = now()
    expect(sections[1].actions[1].label).to_equal("Spend 1 point: Ferocity 2")
    unspent = 0
    expect(#now()).to_equal(0)
  end)

  it("an attempt with Ctrl held is journalled too", function()
    unspent = 1
    ns.TestGlobals.IsControlKeyDown = function() return true end
    expect(Tauracle.Talents:Spend("click").skipped).to_equal("ctrl")
    local e = lastSpend()
    expect(e.data.result).to_equal("ctrl")
    expect(e.data.names).to_equal("Ferocity 2")
    ns.TestGlobals.IsControlKeyDown = function() return false end
  end)
end)
