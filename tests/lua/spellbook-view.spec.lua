-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Core/Facade.lua
-- loads: addon/Tauracle/Core/ClientApi/Base.lua
-- loads: addon/Tauracle/Core/ClientApi/Frames.lua
-- loads: addon/Tauracle/Core/ClientApi/Spellbook.lua
-- loads: addon/Tauracle/Core/Events.lua
-- loads: addon/Tauracle/Core/CombatQueue.lua
-- loads: addon/Tauracle/Kernel/Journal.lua
-- loads: addon/Tauracle/Kernel/Settings.lua
-- loads: addon/Tauracle/Kernel/Features.lua
-- loads: addon/Tauracle/Adapters/Settings/Memory.lua
-- loads: addon/Tauracle/Features/Training/Options.lua
-- loads: addon/Tauracle/Kernel/Notices.lua
-- loads: addon/Tauracle/Display/Dialog.lua
-- loads: addon/Tauracle/Features/Window/Models.lua
-- loads: addon/Tauracle/Display/Window.lua
-- loads: addon/Tauracle/Features/Training/Spellbook.lua
-- loads: addon/Tauracle/Display/SpellbookTraining.lua

local ns = __addon_ns
ns.Settings:Use(ns.SettingsAdapters.Memory.New(), ns.Settings.CombatDeferred, ns.Settings.Journaled)
local api = ns.ClientApi
local View = ns.SpellbookTraining

-- A frame stand-in: shown state, size, scripts, textures made on it; any other method does nothing.
local function fake()
  local f = { shown = true, scripts = {}, textures = {}, width = 600 }
  function f:Show() self.shown = true end
  function f:Hide() self.shown = false end
  function f:SetShown(on) self.shown = on == true end
  function f:IsShown() return self.shown end
  function f:IsVisible() return self.shown end
  function f:SetScript(name, fn) self.scripts[name] = fn end
  function f:SetSize(w, h) self.width, self.height = w, h end
  function f:SetWidth(w) self.width = w end
  function f:GetWidth() return self.width end
  function f:SetHeight(h) self.height = h end
  function f:SetText(t) self.text = t end
  function f:GetText() return self.text end
  function f:GetFrameLevel() return 1 end
  function f:GetStringHeight() return 12 end
  function f:HasFocus() return false end
  function f:CreateFontString() return fake() end
  function f:CreateTexture()
    local t = fake()
    self.textures[#self.textures + 1] = t
    return t
  end
  return setmetatable(f, { __index = function(_, key) if key:match("^%u") then return function() end end end })
end
api.CreateFrame = function() return fake() end
api.InCombat = function() return false end
api.Now = function() return 1 end
api.After = function(_, fn) fn() end
api.SpellName = function(id) return ({ [5176] = "Wrath", [8921] = "Moonfire" })[id] end
TauracleJournal = nil
ns.Journal:Init()

local function lastPath()
  for i = #TauracleJournal.entries, 1, -1 do
    local e = TauracleJournal.entries[i]
    if e.kind == "spellbook-training" then return e.data.path end
  end
end

local moonfire, wrath = fake(), fake()
local book = fake()
api.BookSpells = function() return { { id = 5176, name = "Wrath" }, { id = 8921, name = "Moonfire" } } end
api.ActionAt = function(slot) if slot == 1 then return { kind = "spell", id = 5176, name = "Wrath" } end end
api.SpellBookItems = function() return { { button = wrath, name = "Wrath" }, { button = moonfire, name = "Moonfire" } } end
api.SpellBookState = function() return { tab = 1, searching = false, beside = book } end
local changeHandler
api.OnSpellBookChange = function(_, fn) changeHandler = fn end
local listed
ns.Facade.Training = { List = function(_, _, filter) listed = filter or "" return { groups = {} } end }

describe("The spellbook's training tab", function()
  it("adds the tab to a paged spellbook, journals it, and glows each spell no bar holds", function()
    api.SpellBook = function() return book, true end
    View:Attach()
    expect(lastPath()).to_equal("tab")
    expect(#moonfire.textures).to_equal(1)
    expect(moonfire.textures[1].shown).to_equal(true)
    expect(#wrath.textures).to_equal(0)
    expect(View.root.shown).to_equal(false)
  end)

  it("covers the pages with the Training list when its tab is clicked, and hands them back on a category tab", function()
    View.launcher.scripts.OnClick(View.launcher)
    expect(View.root.shown).to_equal(true)
    expect(listed).to_equal("")
    expect(View.canvas.pools.heading[1].text).to_equal("What can I train?")
    api.SpellBookState = function() return { tab = 2, searching = false, beside = book } end
    changeHandler()
    expect(View.root.shown).to_equal(false)
  end)

  it("drops a glow once the spell is on a bar", function()
    api.ActionAt = function(slot) if slot <= 2 then return { kind = "spell", name = slot == 1 and "Wrath" or "Moonfire" } end end
    changeHandler()
    expect(moonfire.textures[1].shown).to_equal(false)
  end)

  it("hides the tab and every glow when switched off, and journals none", function()
    api.ActionAt = function() return nil end
    ns.Settings:Set("spellbookTraining", false)
    expect(lastPath()).to_equal("none")
    expect(View.launcher.shown).to_equal(false)
    expect(moonfire.textures[1].shown).to_equal(false)
    ns.Settings:Set("spellbookTraining", true)
    expect(lastPath()).to_equal("tab")
  end)

  it("puts a button that opens the window's Training tab in a spellbook without category tabs", function()
    local opened
    ns.Facade.Window = { Open = function(_, tab) opened = tab end }
    View.root, View.launcher, View.book = nil, nil, nil
    api.SpellBook = function() return fake(), false end
    View:Attach()
    expect(lastPath()).to_equal("button")
    View.button.scripts.OnClick(View.button)
    expect(opened).to_equal("training")
  end)
end)
