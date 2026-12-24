-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Spells.lua
-- loads: addon/Tauracle/Core/ClientApi/Settings.lua
-- loads: addon/Tauracle/Core/ClientApi/Group.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/CombatSetup/Options.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/CombatSetup/Service.lua
-- loads: addon/Tauracle/Features/CombatSetup/Confirm.lua
-- loads: addon/Tauracle/Features/CombatSetup/Setup.lua
-- loads: addon/Tauracle/Features/Context/Service.lua
-- loads: addon/Tauracle/Features/Context/Options.lua
-- loads: addon/Tauracle/Features/Context/Live.lua
-- loads: tests/lua/support/Globals.lua
-- json: data/research/bar-roles.json __roles
-- json: data/research/shared-macros.json __shared
-- json: data/research/hunter-beast-mastery.json __hunter

local ns = __addon_ns
local api, Context, Plan = ns.ClientApi, ns.Facade.Context, ns.Plan
TauracleJournal, TauracleCharacter = nil, {}
api.Now = function() return 1 end
ns.Journal:Init()
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)

local function macro(list, name)
  for _, m in ipairs(list) do
    if m.name == name then return m.body end
  end
end
local function shared(class, name) return macro(__shared.classes[class].macros, name) end

local function member(class, role, guid) return { unit = "party", guid = guid or class, class = class, role = role } end
local function party(members, instance)
  return { grouped = true, size = #members + 1, instance = instance or "none", members = members }
end

local function mode(snap, class, tab, specs)
  return Context.Resolve(Context.Classify(snap, __roles, specs or {}), __roles, class, tab)
end

describe("the group context", function()
  local cases = {
    { "solo", { grouped = false, size = 1, members = {} }, "solo", nil },
    { "a group of one", { grouped = true, size = 1, members = {} }, "solo", nil },
    { "a party with an assigned tank", party({ member("PRIEST"), member("WARRIOR", "TANK") }), "group", "tank" },
    {
      "a party whose druid's assigned role is healer",
      party({ member("DRUID", "HEALER"), member("MAGE") }),
      "group",
      "no-tank",
    },
    {
      "a party of classes that cannot tank",
      party({ member("MAGE"), member("PRIEST"), member("ROGUE") }),
      "group",
      "no-tank",
    },
    {
      "a party whose warrior has no role and no spec",
      party({ member("WARRIOR"), member("MAGE") }),
      "group",
      "unknown",
    },
    { "a party in a dungeon with a tank", party({ member("PALADIN", "TANK") }, "party"), "dungeon", "tank" },
    {
      "a raid group",
      { grouped = true, raid = true, size = 10, instance = "none", members = { member("MAGE") } },
      "raid",
      "no-tank",
    },
    { "a party inside a raid instance", party({ member("WARRIOR", "TANK") }, "raid"), "raid", "tank" },
  }
  for _, c in ipairs(cases) do
    it("reads " .. c[1] .. " as " .. c[3] .. (c[4] and (", " .. c[4]) or ""), function()
      local ctx = Context.Classify(c[2], __roles, {})
      expect({ ctx.kind, ctx.tank }).to_equal({ c[3], c[4] })
    end)
  end

  it("infers a tank from a warrior's or druid's inspected spec when no role is assigned", function()
    local snap = party({ member("WARRIOR", nil, "w"), member("MAGE") })
    expect(Context.Classify(snap, __roles, { w = { role = "TANK" } }).tank).to_equal("tank")
    expect(Context.Classify(snap, __roles, { w = { role = "DAMAGER" } }).tank).to_equal("no-tank")
    local druid = party({ member("DRUID", nil, "d") })
    expect(Context.Classify(druid, __roles, { d = { name = "Guardian" } }).tank).to_equal("tank")
    expect(Context.Classify(druid, __roles, { d = { name = "Balance" } }).tank).to_equal("no-tank")
  end)

  it("lets an assigned role decide over the inspected spec", function()
    local snap = party({ member("WARRIOR", "DAMAGER", "w") })
    expect(Context.Classify(snap, __roles, { w = { role = "TANK" } }).tank).to_equal("no-tank")
  end)
end)

describe("the macros each context resolves to, by class and talent tab", function()
  local tank = party({ member("WARRIOR", "TANK") })
  local none = party({ member("MAGE"), member("PRIEST") })
  local unknown = party({ member("DRUID") })
  local dungeonNone = party({ member("MAGE") }, "party")
  local cases = {
    { "a Feral druid solo", { grouped = false }, "DRUID", "Feral Combat", "solo", "solo" },
    { "a Feral druid with a tank (Shred)", tank, "DRUID", "Feral Combat", "group", "group-tank" },
    { "a Feral druid without a tank (Claw)", none, "DRUID", "Feral Combat", "solo", "group-no-tank" },
    { "a Feral druid with a tank unknown", unknown, "DRUID", "Feral Combat", "group", "group-unknown" },
    { "a Restoration druid without a tank", none, "DRUID", "Restoration", "group", "group-no-tank" },
    { "a hunter with a tank (Growl off)", tank, "HUNTER", "Beast Mastery", "group", "group-tank" },
    { "a hunter without a tank (Growl on)", none, "HUNTER", "Beast Mastery", "solo", "group-no-tank" },
    { "a hunter in a dungeon without a tank", dungeonNone, "HUNTER", "Marksmanship", "solo", "group-no-tank" },
    { "a warlock with a tank (Torment off)", tank, "WARLOCK", "Demonology", "group", "group-tank" },
    { "a warlock without a tank (Torment on)", none, "WARLOCK", "Affliction", "solo", "group-no-tank" },
    { "a rogue without a tank", none, "ROGUE", "Combat", "group", "group-no-tank" },
    {
      "a shaman in a raid",
      { grouped = true, raid = true, size = 20, members = { member("WARRIOR", "TANK") } },
      "SHAMAN",
      "Enhancement",
      "group",
      "group-tank",
    },
  }
  for _, c in ipairs(cases) do
    it("plays " .. c[5] .. " for " .. c[1], function() expect({ mode(c[2], c[3], c[4]) }).to_equal({ c[5], c[6] }) end)
  end

  it("labels a context by its kind and tank", function()
    expect(Context.Label(Context.Classify(dungeonNone, __roles, {}), __roles)).to_equal("Dungeon, no tank")
    expect(Context.Label({ kind = "solo", size = 1 }, __roles)).to_equal("Solo")
  end)
end)

describe("the mode in force", function()
  it("puts the player's choice over the profile, the profile over auto, and auto over nothing", function()
    expect(Context.Effective("solo", "tank", true, "group")).to_equal({ mode = "solo", by = "chosen" })
    expect(Context.Effective("auto", "tank", true, "solo")).to_equal({ mode = "tank", by = "profile" })
    expect(Context.Effective("auto", "auto", true, "solo")).to_equal({ mode = "solo", by = "auto" })
    expect(Context.Effective("auto", "auto", false, "solo")).to_equal({ by = "off" })
  end)

  it("words the step frame line for each", function()
    local ctx = { kind = "dungeon", tank = "tank", size = 5 }
    expect(Context.Line({ mode = "group", by = "auto" }, ctx, __roles)).to_equal("Mode: Group (Dungeon, tank)")
    expect(Context.Line({ mode = "solo", by = "chosen" }, ctx, __roles)).to_equal("Mode: Solo (your choice)")
    expect(Context.Line({ mode = "tank", by = "profile" }, ctx, __roles)).to_equal("Mode: Tank (profile)")
    expect(Context.Line({ by = "off" }, ctx, __roles)).to_equal("Mode: auto off")
  end)

  it(
    "reads Mode: Solo, once, for a player out of a group",
    function()
      expect(Context.Line({ mode = "solo", by = "auto" }, { kind = "solo", size = 1 }, __roles)).to_equal("Mode: Solo")
    end
  )
  it("cycles Auto, Solo, Group and only the profiles the class offers", function()
    local druid = Context.Choices(__roles, "DRUID")
    local values = {}
    for i, c in ipairs(druid) do
      values[i] = c.value
    end
    expect(values).to_equal({ "auto", "solo", "group", "tank", "healer" })
    expect(#Context.Choices(__roles, "MAGE")).to_equal(3)
    expect(Context.Next("healer", druid)).to_equal("auto")
    expect(Context.Next("solo", druid)).to_equal("group")
  end)
end)

describe("a macro body with its group conditions settled", function()
  local cases = {
    {
      "the druid finisher in a group",
      shared("DRUID", "TAUR_Finisher"),
      true,
      "#showtooltip\n/startattack\n/cast [form:{?form:9634|5487}] {?407995|99}; [nomod:alt] {1079}; {1328618|1079}",
    },
    {
      "the druid finisher solo",
      shared("DRUID", "TAUR_Finisher"),
      false,
      "#showtooltip\n/startattack\n/cast [form:{?form:9634|5487}] {?407995|99}; [mod:alt] {1079}; {1328618|1079}",
    },
    {
      "the druid builder in a group, Shred unless Alt",
      shared("DRUID", "TAUR_Attack"),
      true,
      "#showtooltip\n/cancelform [mod:ctrl]\n/startattack\n/cast [mod:ctrl]; [form:{?form:9634|5487},mod:alt] {?779}; "
        .. "[form:{?form:9634|5487}] {?1328617|6807}; [noform:{form:768}] {768}; [stealth] {6785|5221|1082}; "
        .. "[nomod:alt] {5221|1082}; {1082}",
    },
    { "the rogue's Feint solo, which casts nothing", shared("ROGUE", "TAUR_Feint"), false, "#showtooltip {1966}" },
    { "the rogue's Feint in a group", shared("ROGUE", "TAUR_Feint"), true, "#showtooltip {1966}\n/cast {1966}" },
    {
      "the shaman imbue in a group, ending at the clause that always runs",
      shared("SHAMAN", "TAUR_Imbue"),
      true,
      "#showtooltip\n/cast {8232|8024|8017}",
    },
    { "the shaman imbue solo", shared("SHAMAN", "TAUR_Imbue"), false, "#showtooltip\n/cast {8232|8017}" },
    {
      "the warlock pet attack with a tank, Torment off",
      shared("WARLOCK", "TAUR_PetAttack"),
      true,
      "/petautocastoff Torment\n/petattack",
    },
    {
      "the warlock pet attack without one, Torment on",
      shared("WARLOCK", "TAUR_PetAttack"),
      false,
      "/petautocaston Torment\n/petattack",
    },
    {
      "the hunter builder with a tank, Growl off",
      macro(__hunter.macros, "TAUR_Builder"),
      true,
      "#showtooltip {75}\n/petautocastoff Growl\n/petfollow [@target,noexists]\n/petattack [@pettarget,noexists]\n/cast !{75}",
    },
    {
      "the hunter builder without one, Growl on",
      macro(__hunter.macros, "TAUR_Builder"),
      false,
      "#showtooltip {75}\n/petautocaston Growl\n/petfollow [@target,noexists]\n/petattack [@pettarget,noexists]\n/cast !{75}",
    },
    {
      "a condition that always holds after one that picks a target, which stays",
      "/cast [@mouseover,help][group] {2061}; {585}",
      true,
      "/cast [@mouseover,help][] {2061}",
    },
  }
  for _, c in ipairs(cases) do
    it("writes " .. c[1], function() expect(Plan.Specialize(c[2], c[3])).to_equal(c[4]) end)
  end

  it("leaves a body without group conditions as it is", function()
    local body = "#showtooltip\n/cast [@mouseover,help,nodead][] {2061}"
    expect(Plan.Specialize(body, true)).to_equal(body)
  end)
end)

describe("the group the game reports", function()
  local saved = {}
  local NAMES = {
    "IsInRaid",
    "IsInGroup",
    "GetNumGroupMembers",
    "GetNumSubgroupMembers",
    "IsInInstance",
    "GetInstanceInfo",
    "UnitExists",
    "UnitIsUnit",
    "UnitClass",
    "UnitGUID",
    "UnitGroupRolesAssigned",
    "issecretvalue",
  }
  local SECRET = {}
  local function withGame(units, fn)
    for _, n in ipairs(NAMES) do
      saved[n] = ns.TestGlobals[n]
    end
    ns.TestGlobals.IsInRaid = function() return false end
    ns.TestGlobals.IsInGroup = function() return true end
    ns.TestGlobals.GetNumGroupMembers = function() return #units + 1 end
    ns.TestGlobals.GetNumSubgroupMembers = function() return #units end
    ns.TestGlobals.IsInInstance = function() return true end
    ns.TestGlobals.GetInstanceInfo = function() return "The Deadmines", "party" end
    ns.TestGlobals.UnitExists = function(u) return units[tonumber(string.match(u, "%d+"))] ~= nil end
    ns.TestGlobals.UnitIsUnit = function() return false end
    ns.TestGlobals.UnitClass = function(u)
      local x = units[tonumber(string.match(u, "%d+"))]
      return x.class, x.class, x.id
    end
    ns.TestGlobals.UnitGUID = function(u) return "guid-" .. u end
    ns.TestGlobals.UnitGroupRolesAssigned = function(u) return units[tonumber(string.match(u, "%d+"))].role end
    ns.TestGlobals.issecretvalue = function(v) return v == SECRET end
    local ok, err = pcall(fn)
    for _, n in ipairs(NAMES) do
      ns.TestGlobals[n] = saved[n]
    end
    if not ok then error(err, 0) end
  end

  it("reads a secret role as no role, so a warrior behind it is an unknown tank", function()
    withGame({ { class = "WARRIOR", id = 1, role = SECRET }, { class = "MAGE", id = 8, role = "NONE" } }, function()
      local snap = api.GroupSnapshot()
      expect({ snap.instance, snap.size, snap.members[1].role, snap.members[2].role, snap.members[1].guid }).to_equal({
        "party",
        3,
        nil,
        nil,
        "guid-party1",
      })
      local ctx = Context.Classify(snap, __roles, {})
      expect({ ctx.kind, ctx.tank }).to_equal({ "dungeon", "unknown" })
    end)
  end)

  it("reads an assigned tank", function()
    withGame(
      { { class = "PALADIN", id = 2, role = "TANK" } },
      function() expect(Context.Classify(api.GroupSnapshot(), __roles, {}).tank).to_equal("tank") end
    )
  end)
end)

describe("switching the macros as the group changes", function()
  local game = { macros = {}, writes = 0, inCombat = false, inspects = 0 }
  local PET = shared("WARLOCK", "TAUR_PetAttack")
  local PLAIN = "/petattack"
  api.InCombat = function() return game.inCombat end
  api.After = function(_, fn) fn() end
  api.PlayerLevel = function() return 30 end
  api.PlayerClass = function() return "WARLOCK" end
  api.TalentTabs = function() return { { name = "Demonology", points = 10 } } end
  api.KnowsSpell = function() return true end
  api.SpellName = function() return nil end
  api.FormIndex = function() return nil end
  api.PlayerHealth = function() return 50, 100, false end
  api.PlayerMana = function() return 50, 100, false end
  api.BagConsumables = function() return {} end
  api.BuffUnits = function() return {} end
  api.UnitHasAura = function() return false end
  api.Macros = function()
    local list = {}
    for name, body in pairs(game.macros) do
      list[#list + 1] = { name = name, body = body }
    end
    return { list = list, free = 10 }
  end
  api.EditMacro = function(name, body)
    if game.inCombat or not game.macros[name] then return false end
    game.writes = game.writes + 1
    game.macros[name] = body
    return true
  end
  api.InspectStart = function()
    game.inspects = game.inspects + 1
    return false
  end
  api.GroupSnapshot = function() return game.snap end
  ns.GeneratedPlan = { barRoles = __roles }
  Plan:Use({
    macros = {
      { name = "TAUR_PetAttack", role = "utility", learnedAt = 10, body = PET },
      { name = "TAUR_Plain", role = "utility", learnedAt = 1, body = PLAIN },
    },
  })
  TauracleCharacter.wizardDone, TauracleCharacter.combatSetup = true, { confirmed = true }
  game.macros = { TAUR_PetAttack = PET, TAUR_Plain = PLAIN }
  game.snap = { grouped = false, size = 1, members = {} }

  local function last()
    local entries = ns.Journal.store.entries
    for i = #entries, 1, -1 do
      if entries[i].kind == "mode-switch" then return entries[i] end
    end
  end

  it("settles solo on load and writes nothing", function()
    Context:Settle("load")
    expect({ game.writes, last().subject, last().data.mode, last().data.context }).to_equal({
      0,
      "load",
      "solo",
      "Solo",
    })
    expect(macro(Plan:Get().macros, "TAUR_PetAttack")).to_equal("/petautocaston Torment\n/petattack")
  end)

  it("rewrites only the pet macro, Torment off, when a tank joins", function()
    game.snap = party({ member("WARRIOR", "TANK"), member("PRIEST") })
    Context:Queue("GROUP_ROSTER_UPDATE")
    expect(game.macros.TAUR_PetAttack).to_equal("/petautocastoff Torment\n/petattack")
    expect({ game.writes, game.macros.TAUR_Plain }).to_equal({ 1, PLAIN })
    local e = last()
    expect({ e.subject, e.data.mode, e.data.by, e.data.context, e.data.macros, e.data.edits }).to_equal({
      "GROUP_ROSTER_UPDATE",
      "group",
      "auto",
      "Group, tank",
      "TAUR_PetAttack",
      1,
    })
  end)

  it("waits for combat to end before switching back when the tank leaves mid-fight", function()
    game.inCombat = true
    game.snap = party({ member("MAGE"), member("PRIEST") })
    Context:Queue("GROUP_ROSTER_UPDATE")
    expect({ game.writes, game.macros.TAUR_PetAttack }).to_equal({ 1, "/petautocastoff Torment\n/petattack" })
    game.inCombat = false
    ns.Events:Dispatch("PLAYER_REGEN_ENABLED")
    expect({ game.writes, game.macros.TAUR_PetAttack }).to_equal({ 2, "/petautocaston Torment\n/petattack" })
    expect(last().data.context).to_equal("Group, no tank")
  end)

  it("keeps a tank unknown when the warrior cannot be inspected, and plays as a group", function()
    game.snap = party({ member("WARRIOR", nil, "w1"), member("MAGE") })
    Context:Queue("GROUP_ROSTER_UPDATE")
    expect({ game.inspects > 0, last().data.context, game.macros.TAUR_PetAttack }).to_equal({
      true,
      "Group, tank unknown",
      "/petautocastoff Torment\n/petattack",
    })
  end)

  it("holds the player's choice of Solo over the group", function()
    ns.Settings:Set("playMode", "solo")
    expect({ game.macros.TAUR_PetAttack, last().data.by }).to_equal({ "/petautocaston Torment\n/petattack", "chosen" })
    ns.Settings:Set("playMode", "auto")
    expect(game.macros.TAUR_PetAttack).to_equal("/petautocastoff Torment\n/petattack")
  end)

  it("gives the macros back their [group] conditions when automatic switching is off", function()
    ns.Settings:Set("autoMode", false)
    expect({ game.macros.TAUR_PetAttack, last().data.by }).to_equal({ PET, "off" })
    ns.Settings:Set("autoMode", true)
  end)

  it("writes nothing while combat setup is off, and says why", function()
    ns.Settings:Set("combatSetup", false)
    local writes = game.writes
    game.snap = { grouped = false, size = 1, members = {} }
    Context:Queue("GROUP_ROSTER_UPDATE")
    expect({ game.writes, last().data.why, last().data.mode }).to_equal({ writes, "off", "solo" })
  end)
end)

describe("a profile the player chose", function()
  it("wins over the auto mode in the plan: the macros keep their conditions for the game", function()
    ns.Settings:Set("playMode", "tank")
    expect({ Plan:Profile(), Plan:Grouped() }).to_equal({ "tank", nil })
    ns.Settings:Set("playMode", "group")
    expect({ Plan:Profile(), Plan:Grouped() }).to_equal({ nil, true })
    ns.Settings:Set("playMode", "auto")
  end)
end)
