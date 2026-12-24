-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Map.lua
-- loads: addon/Tauracle/Core/ClientApi/Comms.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Provenance.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Plan.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Quests/Options.lua
-- loads: addon/Tauracle/Kernel/SourceRegistry.lua
-- loads: addon/Tauracle/Features/Quests/Objectives.lua
-- loads: addon/Tauracle/Features/Quests/Spots.lua
-- loads: addon/Tauracle/Features/Quests/Share.lua
-- loads: addon/Tauracle/Features/Quests/Sync.lua
-- loads: tests/lua/support/Globals.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local clock = 5000000
api.Now = function() return clock end
api.InCombat = function() return false end
api.After = function() end
api.PlayerName = function() return "Me" end
local gamePlayerRealm = api.PlayerRealm
api.PlayerRealm = function() return "Homerealm" end
local group, guild = { "Ann", "Bob", "Cid-Otherrealm" }, { "Ann-Homerealm", "Gus-Homerealm" }
api.GroupNames = function() return group end
api.GuildNames = function() return guild end
api.GroupChannel = function() return "PARTY" end
api.InGuild = function() return true end
local sent = {}
local gameSend = api.SendAddon
api.SendAddon = function(prefix, text, channel) sent[#sent + 1] = { prefix = prefix, text = text, channel = channel } end
api.MapToWorld = function(uiMapId, x, y)
  if uiMapId == 1413 then return x * 1000, y * 1000, 1 end
end

api.PlayerMapId = function() return nil end
local lines, quests = {}, {}
api.QuestObjectives = function(id) return lines[id] or {} end

TauracleJournal = nil
ns.Journal:Init()
local registry = ns.SourceRegistry.New()
registry:Register({
  id = "Quests",
  trust = "verified",
  probe = function() return true end,
  provides = {
    QuestSource = {
      Quest = function(_, id)
        if id == 50 then
          return {
            id = 50,
            objectives = { { points = { { uiMapId = 1413, x = 0.3, y = 0.3 } } }, { points = {} } },
            extraObjectives = {},
          }
        end
        return quests[id]
      end,
    },
  },
})
registry:Load()
ns.Sources = registry

local Share, Sync = ns.QuestShare, ns.QuestSync
local function spot(x, y) return string.format("T1~S;50;1;1;%d;%d;Raptor Camp", x, y) end
local function receive(text, channel, sender) return Sync:Receive("Tauracle", text, channel, sender) end
local function reset()
  Share:Clear()
  Share.ResetRates()
end
local function resetSending()
  sent = {}
  Sync.queue, Sync.sending = {}, false
end
local function keysOf(t)
  local keys = {}
  for key in pairs(t) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

describe("A shared spot", function()
  it("is refused on a channel other than party, raid or guild", function()
    reset()
    expect(receive(spot(310, 310), "WHISPER", "Ann")).to_equal(0)
    expect(receive(spot(310, 310), "SAY", "Ann")).to_equal(0)
    expect((Share:Counts())).to_equal(0)
  end)

  it("is refused from the player and from anyone not in the group, or not in the guild on the guild channel", function()
    reset()
    expect(receive(spot(310, 310), "PARTY", "Me-Homerealm")).to_equal(0)
    expect(receive(spot(310, 310), "PARTY", "Gus")).to_equal(0)
    expect(receive(spot(310, 310), "GUILD", "Bob")).to_equal(0)
    expect(receive(spot(310, 310), "PARTY", "Ann-Homerealm")).to_equal(1)
    expect(receive(spot(310, 310), "PARTY", "Cid-Otherrealm")).to_equal(1)
    expect(receive(spot(312, 310), "GUILD", "Gus-Homerealm")).to_equal(1)
  end)

  it(
    'is refused from the player when the client writes the sender "Name Realm", and others\' match their roster names',
    function()
      reset()
      guild[#guild + 1] = "Me Homerealm"
      expect(receive(spot(310, 310), "GUILD", "Me Homerealm")).to_equal(0)
      expect(receive(spot(310, 310), "PARTY", "Me")).to_equal(0)
      guild[#guild] = "Hal Homerealm"
      expect(receive(spot(310, 310), "GUILD", "Hal Homerealm")).to_equal(1)
      expect(receive(spot(312, 310), "PARTY", "Ann Homerealm")).to_equal(1)
      expect(receive(spot(312, 310), "PARTY", "Cid Otherrealm")).to_equal(1)
      guild[#guild] = nil
      expect(keysOf(Share:Store()["50:o1"])).to_equal({ "Ann", "Cid-Otherrealm", "Hal" })
    end
  )

  it(
    'drops the player\'s own spots kept under "Name Realm" on login, and files the rest under one name each',
    function()
      reset()
      local store = Share:Store()
      store["50:o1"] = {
        ["Me Homerealm"] = { x = 300, y = 300, inst = 1, t = clock },
        ["Bob Homerealm"] = { x = 300, y = 300, inst = 1, t = clock - 5 },
        Bob = { x = 310, y = 300, inst = 1, t = clock },
      }
      store["50:o2"] = { ["Me-Homerealm"] = { x = 300, y = 300, inst = 1, t = clock } }
      expect(Share.Tidy(store, "Me", "Homerealm")).to_equal(2)
      expect(store["50:o2"]).to_be_nil()
      expect({ keysOf(store["50:o1"]), store["50:o1"].Bob.x }).to_equal({ { "Bob" }, 310 })
    end
  )

  it("reads the realm from GetRealmName when the normalized name is missing", function()
    local saved = { GetNormalizedRealmName, GetRealmName }
    ns.TestGlobals.GetNormalizedRealmName, ns.TestGlobals.GetRealmName =
      function() return nil end, function() return "Home Realm" end
    expect(gamePlayerRealm()).to_equal("HomeRealm")
    expect(Share.IsSelf("Turok Home Realm", "Turok", gamePlayerRealm())).to_equal(true)
    expect(Share.IsSelf("Turok-Otherrealm", "Turok", gamePlayerRealm())).to_equal(false)
    ns.TestGlobals.GetNormalizedRealmName, ns.TestGlobals.GetRealmName = saved[1], saved[2]
  end)

  it("is refused outside the objective's spawn area, and for an objective QuestieDB has no spawns for", function()
    reset()
    expect(receive(spot(700, 700), "PARTY", "Ann")).to_equal(0)
    expect(receive("T1~S;50;2;1;310;310;", "PARTY", "Ann")).to_equal(0)
    expect(receive("T1~S;51;1;1;310;310;", "PARTY", "Ann")).to_equal(0)
    expect(receive(spot(590, 300), "PARTY", "Ann")).to_equal(1)
  end)

  it("is checked against the objective the log lists at its index, once the quest data is there", function()
    reset()
    lines[52] = { { text = "Raptor slain: 0/6" }, { text = "Claw: 0/4" } }
    expect(receive("T1~S;52;1;1;810;810;", "PARTY", "Ann")).to_equal(0)
    quests[52] = {
      id = 52,
      objectives = {
        { name = "Claw", points = { { uiMapId = 1413, x = 0.1, y = 0.1 } } },
        { name = "Raptor", points = { { uiMapId = 1413, x = 0.8, y = 0.8 } } },
      },
    }
    expect(receive("T1~S;52;1;1;810;810;", "PARTY", "Ann")).to_equal(1)
    expect(receive("T1~S;52;1;1;110;110;", "PARTY", "Bob")).to_equal(0)
  end)

  it("shows at once, unverified, while one sender alone has it, and stays off the route", function()
    reset()
    receive(spot(310, 310), "PARTY", "Ann")
    receive(spot(311, 310), "PARTY", "Ann")
    expect(ns.QuestSpots:Best(50, 1)).to_be_nil()
    local best, origin, senders = ns.QuestSpots:Best(50, 1, true)
    expect({ best.x, best.y, best.verified, best.senders, origin, senders }).to_equal({
      311,
      310,
      false,
      { "Ann" },
      "unverified",
      1,
    })
  end)

  it("turns verified once a second sender finishes it within the merge radius, as their average", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    receive(spot(340, 300), "PARTY", "Bob")
    local best, origin, senders = ns.QuestSpots:Best(50, 1)
    expect({ best.x, best.y, best.inst, best.sub, best.verified, origin, senders }).to_equal({
      320,
      300,
      1,
      "Raptor Camp",
      true,
      "shared",
      2,
    })
    expect(best.senders).to_equal({ "Ann", "Bob" })
  end)

  it("stays unverified, the newest shown, when the two senders are farther apart than the merge radius", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    clock = clock + 1
    receive(spot(400, 300), "PARTY", "Bob")
    clock = clock - 1
    expect(ns.QuestSpots:Best(50, 1)).to_be_nil()
    local best, origin = ns.QuestSpots:Best(50, 1, true)
    expect({ best.x, best.senders, origin }).to_equal({ 400, { "Bob" }, "unverified" })
  end)

  it("turns verified when the player finishes the objective within the merge radius, and not farther away", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    expect(Share:Completed("50:o1", { x = 400, y = 300, inst = 1 })).to_equal(0)
    expect(ns.QuestSpots:Best(50, 1)).to_be_nil()
    expect(Share:Completed("50:o1", { x = 340, y = 320, inst = 1 })).to_equal(1)
    local best, origin, senders = ns.QuestSpots:Best(50, 1)
    expect({ best.x, best.verified, origin, senders }).to_equal({ 300, true, "shared", 1 })
    receive(spot(305, 300), "PARTY", "Ann")
    expect((ns.QuestSpots:Best(50, 1)).verified).to_equal(true)
  end)

  it("is seen only from within the merge radius", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    expect(Share:Seen("50:o1", { x = 380, y = 300, inst = 1 })).to_equal(false)
    expect(Share:Seen("50:o1", nil)).to_equal(false)
    expect((Share:Spot("50:o1")).verified).to_equal(false)
    expect(Share:Seen("50:o1", { x = 350, y = 300, inst = 1 })).to_equal(true)
    expect((Share:Spot("50:o1")).verified).to_equal(true)
  end)

  it("is hidden for the player by Wrong spot, which sends a dispute old clients skip", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    local dispute = Share:Wrong(50, 1, "Me")
    expect(dispute).to_equal({ questId = 50, index = 1, inst = 1, x = 300, y = 300, dispute = true })
    expect(ns.QuestSpots:Best(50, 1, true)).to_be_nil()
    receive(spot(302, 300), "PARTY", "Ann")
    expect(ns.QuestSpots:Best(50, 1, true)).to_be_nil()
    resetSending()
    Sync:Offer(dispute)
    expect(sent[1].text).to_equal("T1~D;50;1;1;300.0;300.0;")
    expect(Share.Decode("T1~S;50;1;1;300;300;Den~D;50;1;1;300;300;")).to_equal({
      { questId = 50, index = 1, inst = 1, x = 300, y = 300, sub = "Den" },
      { questId = 50, index = 1, inst = 1, x = 300, y = 300, dispute = true },
    })
  end)

  it(
    "is dropped for everyone hearing two disputes from different players, and not taken back while it lasts",
    function()
      reset()
      receive(spot(300, 300), "PARTY", "Ann")
      expect(receive("T1~D;50;1;1;310;300;", "PARTY", "Bob")).to_equal(1)
      expect(ns.QuestSpots:Best(50, 1, true).x).to_equal(300)
      expect(receive("T1~D;50;1;1;310;300;", "PARTY", "Bob")).to_equal(1)
      expect(ns.QuestSpots:Best(50, 1, true).x).to_equal(300)
      expect(receive("T1~D;50;1;1;300;300;", "GUILD", "Gus-Homerealm")).to_equal(1)
      expect(ns.QuestSpots:Best(50, 1, true)).to_be_nil()
      expect(receive(spot(305, 300), "PARTY", "Ann")).to_equal(0)
      expect(ns.QuestSpots:Best(50, 1, true)).to_be_nil()
      expect(receive(spot(500, 300), "PARTY", "Ann")).to_equal(1)
      expect(ns.QuestSpots:Best(50, 1, true).x).to_equal(500)
    end
  )

  it("counts the player's own Wrong spot as one of the two disputes", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    receive(spot(310, 300), "PARTY", "Bob")
    Share:Wrong(50, 1, "Me")
    receive("T1~D;50;1;1;305;300;", "GUILD", "Gus-Homerealm")
    for _, s in pairs(Share:Store()["50:o1"]) do
      expect({ s.hidden, s.dropped }).to_equal({ true, true })
    end
  end)

  it("ranks below the player's own spot", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    receive(spot(300, 300), "PARTY", "Bob")
    ns.QuestSpots:Record(50, 1, { x = 900, y = 900, inst = 1 })
    local best, origin = ns.QuestSpots:Best(50, 1)
    expect({ best.x, origin }).to_equal({ 900, "own" })
    ns.QuestSpots:Own()["50:o1"] = nil
  end)

  it("loses UI escape codes and is cut to 40 characters", function()
    expect(Share.Clean("|cffff0000Red|r |TInterface\\Icons\\X:0|tCave |Hitem:1|h[Sword]|h ~;")).to_equal(
      "Red Cave [Sword]"
    )
    expect(#Share.Clean(string.rep("a", 60))).to_equal(40)
    reset()
    receive("T1~S;50;1;1;300;300;|cff00ff00Evil|r Den", "PARTY", "Ann")
    expect(Share:Store()["50:o1"].Ann.sub).to_equal("Evil Den")
  end)

  it("is taken at most 30 a minute and 300 a session from one sender", function()
    reset()
    local kept = 0
    for i = 1, 40 do
      kept = kept + receive(string.format("T1~S;50;1;1;%d;300;", 300 + i % 2), "PARTY", "Ann")
    end
    expect(kept).to_equal(30)
    clock = clock + 61
    expect(receive(spot(300, 300), "PARTY", "Ann")).to_equal(1)
    clock = clock - 61
  end)

  it("keeps at most CAP spots in all, dropping the oldest, and five senders a spot", function()
    reset()
    local cap = Share.CAP
    Share.CAP = 2
    local store = {}
    local deps =
      { self = "Me", realm = "Homerealm", member = function() return true end, area = function() return true end }
    for i, name in ipairs({ "Ann", "Bob", "Cid" }) do
      Share.Receive(
        store,
        string.format("T1~S;%d;1;1;300;300;", 60 + i),
        { channel = "PARTY", sender = name, now = clock + i },
        deps
      )
    end
    expect(keysOf(store)).to_equal({ "62:o1", "63:o1" })
    Share.CAP = cap
    store = {}
    for i = 1, 7 do
      Share.Receive(store, "T1~S;70;1;1;300;300;", { channel = "PARTY", sender = "P" .. i, now = clock }, deps)
    end
    expect(#keysOf(store["70:o1"])).to_equal(5)
  end)

  it("is forgotten after 30 days", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    receive(spot(300, 300), "PARTY", "Bob")
    clock = clock + 31 * 24 * 3600
    expect(ns.QuestSpots:Best(50, 1)).to_be_nil()
    Share.Prune(Share:Store(), clock)
    expect(Share:Store()["50:o1"]).to_be_nil()
    clock = 5000000
  end)

  it("is cleared by the Tools button's command, all of it", function()
    reset()
    receive(spot(300, 300), "PARTY", "Ann")
    receive(spot(300, 300), "PARTY", "Bob")
    expect({ Share:Counts() }).to_equal({ 2, 1 })
    expect(Share:Clear()).to_equal(2)
    expect({ Share:Counts() }).to_equal({ 0, 0 })
  end)

  it("is kept for the session and cleared before the settings store is bound", function()
    local adapter = ns.Settings.adapter
    ns.Settings.adapter = nil
    receive(spot(300, 300), "PARTY", "Ann")
    local before, cleared = (Share:Counts()), Share:Clear()
    local after = (Share:Counts())
    ns.Settings.adapter = adapter
    expect({ before, cleared, after }).to_equal({ 1, 1, 0 })
  end)

  it("is ignored with the switch off", function()
    reset()
    ns.Features:Set("shareSpots", false)
    expect(receive(spot(300, 300), "PARTY", "Ann")).to_equal(0)
    ns.Features:Set("shareSpots", true)
  end)
end)

describe("Sending", function()
  it("packs spots into messages of at most 250 bytes that decode to the same spots", function()
    local entries = {}
    for i = 1, 12 do
      entries[i] = { questId = 1000 + i, index = 1, inst = 1, x = -1234.56, y = 9876.5, sub = "Shriekling Den" }
    end
    local messages = Share.Pack(entries)
    local back = {}
    for _, m in ipairs(messages) do
      expect(#m <= 250).to_equal(true)
      for _, e in ipairs(Share.Decode(m)) do
        back[#back + 1] = e
      end
    end
    expect(#messages > 1).to_equal(true)
    expect(#back).to_equal(12)
    expect(back[12]).to_equal({ questId = 1012, index = 1, inst = 1, x = -1234.6, y = 9876.5, sub = "Shriekling Den" })
  end)

  it("offers a spot the player learned to the group and the guild, one message each", function()
    resetSending()
    Sync:Offer({ questId = 50, index = 1, inst = 1, x = 300, y = 300 })
    expect(#sent).to_equal(1)
    expect({ sent[1].prefix, sent[1].channel, sent[1].text }).to_equal({
      "Tauracle",
      "PARTY",
      "T1~S;50;1;1;300.0;300.0;",
    })
    expect(Sync.queue[1].channel).to_equal("GUILD")
  end)

  it("keeps sending after the game refuses a message", function()
    local stubSend, scheduled, calls = api.SendAddon, {}, 0
    api.After = function(_, fn) scheduled[#scheduled + 1] = fn end
    ns.TestGlobals.C_ChatInfo = {
      SendAddonMessage = function(_, _, channel)
        calls = calls + 1
        if calls == 1 then error("throttled") end
        sent[#sent + 1] = { channel = channel }
      end,
    }
    api.SendAddon = gameSend
    resetSending()
    Sync:Offer({ questId = 50, index = 1, inst = 1, x = 300, y = 300 })
    expect({ calls, #sent }).to_equal({ 1, 0 })
    table.remove(scheduled, 1)()
    expect(sent).to_equal({ { channel = "GUILD" } })
    table.remove(scheduled, 1)()
    expect(Sync.sending).to_equal(false)
    Sync:Offer({ questId = 50, index = 2, inst = 1, x = 300, y = 300 })
    expect(sent[2]).to_equal({ channel = "PARTY" })
    api.SendAddon, api.After, C_ChatInfo = stubSend, function() end, nil
  end)

  it("sends the player's own spots to the group only when the group grows, at most every ten minutes", function()
    resetSending()
    Sync.groupSize, Sync.lastFull = 0, nil
    ns.QuestSpots:Record(50, 1, { inst = 1, x = 300, y = 300 }, nil)
    Sync:Roster()
    expect(sent).to_equal({ { prefix = "Tauracle", channel = "PARTY", text = "T1~S;50;1;1;300.0;300.0;" } })
    expect({ #Sync.queue, Sync.sending }).to_equal({ 0, true })
    Sync.groupSize = 0
    Sync:Roster()
    expect({ #sent, #Sync.queue }).to_equal({ 1, 0 })
    ns.QuestSpots:Own()["50:o1"] = nil
  end)

  it("sends nothing with the switch off", function()
    resetSending()
    ns.Features:Set("shareSpots", false)
    expect(Sync:Offer({ questId = 50, index = 1, inst = 1, x = 300, y = 300 })).to_equal(0)
    expect(#sent).to_equal(0)
    ns.Features:Set("shareSpots", true)
  end)
end)
