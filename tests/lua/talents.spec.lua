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
-- loads: addon/Tauracle/Features/Talents/Service.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
api.Now = function() return 1 end
local ranks = { Ferocity = 1 }
api.TalentRanks = function() return ranks end
local unspent = 1
api.UnspentTalentPoints = function() return unspent end
local printed = {}
api.Print = function(text) printed[#printed + 1] = text end
ns.Notices = { Say = function(_, text) api.Print(text) end }

ns.Plan:Use({ sourcePriority = {}, talentBuild = {
  { level = 10, talent = "Ferocity", tree = "Feral Combat", rank = 1 },
  { level = 11, talent = "Ferocity", tree = "Feral Combat", rank = 2 },
  { level = 12, talent = "Feral Instinct", tree = "Feral Combat", rank = 1 },
} })

TauracleJournal = nil
ns.Journal:Init()

describe("Talents service", function()
  it("names the first plan step not yet spent as the next point", function()
    local nextStep = Tauracle.Talents:Next()
    expect(nextStep.talent).to_equal("Ferocity")
    expect(nextStep.rank).to_equal(2)
    expect(nextStep.index).to_equal(2)
  end)

  it("moves on once that point is spent", function()
    ranks.Ferocity = 2
    expect(Tauracle.Talents:Next().talent).to_equal("Feral Instinct")
  end)

  it("has no next point when the plan is fully spent", function()
    ranks["Feral Instinct"] = 1
    expect(Tauracle.Talents:Next()).to_be_nil()
    ranks.Ferocity, ranks["Feral Instinct"] = 1, nil
  end)

  it("tells the player where to spend an unspent point and records it", function()
    printed = {}
    Tauracle.Talents:Notify()
    expect(printed[1]).to_equal("Tauracle: next talent point: Ferocity 2 (Feral Combat). Spend it with one click in the Training tab or beside the talent window")
    local last = TauracleJournal.entries[#TauracleJournal.entries]
    expect(last.kind).to_equal("talent-next")
    expect(last.data.talent).to_equal("Ferocity")
    local count = #TauracleJournal.entries
    Tauracle.Talents:Notify()
    expect(#printed).to_equal(2)
    expect(#TauracleJournal.entries).to_equal(count)
  end)

  it("says nothing with no unspent point", function()
    printed, unspent = {}, 0
    Tauracle.Talents:Notify()
    expect(#printed).to_equal(0)
    unspent = 1
  end)

  it("lists the plan with the next step marked, for the talent panel", function()
    local lines = Tauracle.Talents:PlanLines(3)
    expect(lines[1]).to_equal("  10 Ferocity 1 (Feral Combat)")
    expect(lines[2]).to_equal("> 11 Ferocity 2 (Feral Combat)")
    expect(#lines).to_equal(3)
  end)
end)

local tree, staged, committed, ctrl, inCombat, commitOk, dead
local function resetTree()
  tree = { Ferocity = { canPurchase = true }, ["Feral Instinct"] = { canPurchase = true }, Furor = { canPurchase = true } }
  staged, committed, ctrl, inCombat, commitOk, dead = {}, {}, false, false, true, false
end
resetTree()
api.InCombat = function() return inCombat end
api.PlayerDead = function() return dead end
api.ModifierHeld = function() return ctrl end
api.After = function(_, fn) fn() end
api.TalentNode = function(name)
  local n = tree[name]
  return n and { configId = 1, nodeId = name, canPurchase = n.canPurchase }
end
api.StageTalent = function(node)
  staged[#staged + 1] = node.nodeId
  return true
end
api.CommitTalents = function()
  if not commitOk then
    staged = {}
    return false
  end
  for _, name in ipairs(staged) do
    committed[#committed + 1] = name
    ranks[name] = (ranks[name] or 0) + 1
  end
  staged = {}
  return true
end
ns.Plan:Use({ sourcePriority = {}, talentBuild = {
  { level = 10, talent = "Ferocity", tree = "Feral Combat", rank = 1 },
  { level = 11, talent = "Ferocity", tree = "Feral Combat", rank = 2 },
  { level = 12, talent = "Feral Instinct", tree = "Feral Combat", rank = 1 },
  { level = 13, talent = "Furor", tree = "Restoration", rank = 1 },
} })

describe("Spending talent points", function()
  it("One click offers exactly the plan's next points and spends them, in one commit", function()
    ranks, unspent, printed = { Ferocity = 1 }, 2, {}
    local action = Tauracle.Talents:SpendAction()
    expect(action.label).to_equal("Spend 2 points: Ferocity 2, Feral Instinct 1")
    action.run()
    expect(committed).to_equal({ "Ferocity", "Feral Instinct" })
    expect(ranks.Furor).to_be_nil()
    expect(printed[#printed]).to_equal("Tauracle: spent: Ferocity 2, Feral Instinct 1")
  end)

  it("Automatic spends a new point when the level's point arrives, but only out of combat", function()
    resetTree()
    ns.Settings:Set("talentSpend", "auto")
    ranks, unspent = { Ferocity = 2, ["Feral Instinct"] = 1 }, 1
    inCombat = true
    ns.Events:Dispatch("PLAYER_LEVEL_UP", 13)
    expect(#committed).to_equal(0)
    inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect(committed).to_equal({ "Furor" })
    expect(printed[#printed]).to_equal("Tauracle: spent: Furor 1")
  end)

  it("spends nothing while dead or a ghost, then spends the point once alive", function()
    resetTree()
    ns.Settings:Set("talentSpend", "auto")
    ranks, unspent = { Ferocity = 2, ["Feral Instinct"] = 1 }, 1
    dead = true
    expect(Tauracle.Talents:Spend("auto").skipped).to_equal("dead")
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD")
    expect(#staged + #committed).to_equal(0)
    dead = false
    ns.Events:Dispatch("PLAYER_ENTERING_WORLD")
    expect(committed).to_equal({ "Furor" })
  end)

  it("Off does nothing, by click or by event", function()
    resetTree()
    ns.Settings:Set("talentSpend", "off")
    ranks, unspent = { Ferocity = 1 }, 1
    expect(Tauracle.Talents:SpendAction()).to_be_nil()
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    expect(#committed).to_equal(0)
  end)

  it("stops at a plan talent the game will not take yet, spends nothing past it and says why, once", function()
    resetTree()
    ns.Settings:Set("talentSpend", "auto")
    ranks, unspent, printed = { Ferocity = 2 }, 2, {}
    tree["Feral Instinct"].canPurchase = false
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    expect(#committed).to_equal(0)
    expect(printed[1]).to_equal("Tauracle: the plan's next talent, Feral Instinct 1 (Feral Combat), was not spent: it cannot be learned yet (its tier or prerequisite is missing). Spend it yourself.")
    ns.Events:Dispatch("CHARACTER_POINTS_CHANGED")
    expect(#printed).to_equal(1)
  end)

  it("skips while Ctrl is held, and spends nothing when the game does not save the points", function()
    resetTree()
    ns.Settings:Set("talentSpend", "click")
    ranks, unspent = { Ferocity = 1 }, 1
    ctrl = true
    expect(Tauracle.Talents:Spend("click").skipped).to_equal("ctrl")
    expect(#staged + #committed).to_equal(0)
    ctrl, commitOk = false, false
    local result = Tauracle.Talents:Spend("click")
    expect(#result.spent).to_equal(0)
    expect(ranks.Ferocity).to_equal(1)
    ns.Settings:Reset("talentSpend")
  end)
end)
