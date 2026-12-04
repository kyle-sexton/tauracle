local _, ns = ...

local api = ns.ClientApi

local WIDTH, TOP, BOTTOM, INSET, SCROLLBAR = 640, 70, 16, 16, 26
local INNER = WIDTH - 2 * INSET - SCROLLBAR
local GAP, BUTTON_W, BUTTON_H, PER_ROW = 10, 180, 22, 3
local APP = "Tauracle"

local WindowView = {}

--- A button's width for a label `textWidth` wide: the usual width, or wider to fit the label.
function WindowView.ButtonWidth(textWidth) return math.max(BUTTON_W - 6, math.ceil(textWidth or 0) + 24) end

--- The rows a list of sections draws, top to bottom: { kind = "heading" | "search" | "spell" | "line" | "actions" |
--- "input" | "choice", ... }. A section's spells come before its lines; plain buttons share rows of three; a button
--- with an input takes its own row. With widthOf(label) (its text's width) and the `room` across, each actions row
--- holds its buttons' `widths`, fitted to their labels, and starts a new row when the next button would not fit.
function WindowView.Rows(sections, widthOf, room)
  local rows = {}
  for i, s in ipairs(sections) do
    if i > 1 then rows[#rows + 1] = { kind = "gap" } end
    if s.toggle then
      rows[#rows + 1] = { kind = "toggle", text = s.title, toggle = s.toggle }
    elseif s.title and s.title ~= "" then
      rows[#rows + 1] = { kind = "heading", text = s.title }
    end
    if s.choice then rows[#rows + 1] = { kind = "choice", choice = s.choice } end
    if s.search then rows[#rows + 1] = { kind = "search", search = s.search } end
    for _, spell in ipairs(s.spells or {}) do rows[#rows + 1] = { kind = "spell", spell = spell, tone = s.tone } end
    for _, quest in ipairs(s.quests or {}) do rows[#rows + 1] = { kind = "quest", quest = quest } end
    for _, line in ipairs(s.lines or {}) do rows[#rows + 1] = { kind = "line", text = (string.gsub(line, "^Tauracle: ", "")) } end
    local plain
    for _, a in ipairs(s.actions or {}) do
      if a.input then
        rows[#rows + 1] = { kind = "input", action = a }
        plain = nil
      else
        local w = widthOf and WindowView.ButtonWidth(widthOf(a.label))
        if not plain or #plain.actions >= PER_ROW or (w and room and plain.used + 6 + w > room) then
          plain = { kind = "actions", actions = {}, widths = widthOf and {} or nil, used = -6 }
          rows[#rows + 1] = plain
        end
        plain.actions[#plain.actions + 1] = a
        if w then plain.widths[#plain.actions] = w end
        plain.used = plain.used + 6 + (w or BUTTON_W - 6)
      end
    end
  end
  return rows
end

local SPELL_H, ICON, RIGHT_W = 20, 18, 110
local QUEST_H, QUEST_RIGHT, CONTROL = 18, 150, 16
local FIXED = { gap = GAP, heading = 20, toggle = 20, actions = BUTTON_H + 6, input = BUTTON_H + 6, choice = 32,
  search = BUTTON_H + 6, spell = SPELL_H, quest = QUEST_H }

function WindowView.RowHeight(row, measure)
  return FIXED[row.kind] or (math.max(measure(row.text), 12) + 3)
end

local function pool(self, kind, make)
  local p = self.pools[kind]
  if not p then
    p = { used = 0 }
    self.pools[kind] = p
  end
  p.used = p.used + 1
  local region = p[p.used]
  if not region then
    region = make()
    p[p.used] = region
  end
  region:ClearAllPoints()
  region:Show()
  return region
end

local function hideAll(self)
  for _, p in pairs(self.pools) do
    for i = 1, #p do p[i]:Hide() end
    p.used = 0
  end
end

local function fontString(self, kind, template)
  return pool(self, kind, function()
    local s = self.content:CreateFontString(nil, "OVERLAY", template)
    s:SetJustifyH("LEFT")
    s:SetJustifyV("TOP")
    s:SetWordWrap(true)
    s:SetWidth(self.width or INNER)
    return s
  end)
end

local function button(self, parent)
  local b = pool(self, "button", function() return api.CreateFrame("Button", nil, parent or self.content, "UIPanelButtonTemplate") end)
  b:SetSize(BUTTON_W - 6, BUTTON_H)
  return b
end

local function run(action, input)
  ns.Facade.Window:Run(action, input)
end

-- WhatsTraining's colours: green for Available Now, blue for Coming Soon, red for Not Yet Available.
local TONES = { now = { 0.25, 1, 0.25 }, soon = { 0.4, 0.7, 1 }, later = { 1, 0.35, 0.35 } }
local NO_ICON = 134400

local function spellButton(self)
  local width = self.width or INNER
  return pool(self, "spell", function()
    local b = api.CreateFrame("Button", nil, self.content)
    b:SetSize(width, SPELL_H)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(ICON, ICON)
    b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.label:SetPoint("LEFT", b, "LEFT", ICON + 6, 0)
    b.label:SetWidth(width - ICON - 6 - RIGHT_W)
    b.label:SetJustifyH("LEFT")
    b.label:SetWordWrap(false)
    b.right = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.right:SetPoint("RIGHT", b, "RIGHT", 0, 0)
    b.right:SetWidth(RIGHT_W)
    b.right:SetJustifyH("RIGHT")
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b:SetScript("OnLeave", function() api.HideTooltip() end)
    return b
  end)
end

-- One spell of the Training tab's list: icon, name in its section's colour with the notes in gray, cost and level on
-- the right; hover shows the game's tooltip, a click points the route at the nearest trainer for a trainer spell
-- (Route:Train) or opens the map where a quest-taught spell's quest starts, Shift-click links the spell in chat and
-- right-click puts it, every rank, on the ignore list.
local function placeSpell(self, row, y)
  local e, b = row.spell, spellButton(self)
  b:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -y)
  b.icon:SetTexture(e.icon or NO_ICON)
  b.label:SetText(e.text .. (e.note and ("  |cff9d9d9d" .. e.note .. "|r") or ""))
  local c = TONES[row.tone] or TONES.now
  b.label:SetTextColor(c[1], c[2], c[3])
  b.right:SetText(e.right)
  b:SetScript("OnEnter", function(f) api.ShowSpellTooltip(f, e.spellId, e.tooltip) end)
  b:SetScript("OnClick", function(_, mouse)
    if mouse == "RightButton" then
      local name = api.SpellName(e.spellId)
      if name and ns.Facade.Training then ns.Facade.Training:SetIgnored(name, true) end
    elseif api.ShiftDown() then
      api.LinkSpell(e.spellId)
    elseif e.trainer and ns.Facade.Route then
      ns.Facade.Route:Train(api.SpellName(e.spellId) or e.text)
    elseif e.wait then
      ns.Notices:Say(e.wait)
    elseif e.uiMapId then
      ns.CombatQueue:Run(function() api.OpenWorldMap(e.uiMapId) end)
    end
  end)
end

-- The spell list's search box: each key the player types filters the list (the canvas's onFilter, else
-- Window:SetTrainingFilter).
local function placeSearch(self, row, y)
  local label = fontString(self, "label", "GameFontNormal")
  label:SetText("Search")
  label:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -(y + 5))
  local box = pool(self, "search", function()
    local e = api.CreateFrame("EditBox", nil, self.content, "InputBoxTemplate")
    e:SetAutoFocus(false)
    e:SetSize(240, 20)
    e:SetScript("OnTextChanged", function(f, typed)
      if not typed then return end
      if self.onFilter then self.onFilter(f:GetText()) else ns.Facade.Window:SetTrainingFilter(f:GetText()) end
    end)
    e:SetScript("OnEnterPressed", function(f) f:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(f) f:ClearFocus() end)
    return e
  end)
  box:SetPoint("TOPLEFT", self.content, "TOPLEFT", 66, -(y + 1))
  if box:GetText() ~= row.search.value then box:SetText(row.search.value) end
end

local DIFFICULTY = { trivial = { 0.753, 0.753, 0.753 }, easy = { 0.251, 0.753, 0.251 }, fair = { 1, 1, 0 },
  difficult = { 1, 0.502, 0.251 }, impossible = { 1, 0.102, 0.102 } }
local KEPT, NOT_KEPT = "Interface\\Buttons\\UI-CheckBox-Check", "Interface\\Buttons\\UI-CheckBox-Check-Disabled"
local ABANDON = "Interface\\Buttons\\UI-GroupLoot-Pass-Up"

local function control(b, key)
  local c = api.CreateFrame("Button", nil, b)
  c:SetSize(CONTROL, CONTROL)
  c.icon = c:CreateTexture(nil, "ARTWORK")
  c.icon:SetAllPoints(c)
  c:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  c:SetScript("OnLeave", function() api.HideTooltip() end)
  b[key] = c
  return c
end

local function questButton(self)
  local width = self.width or INNER
  return pool(self, "quest", function()
    local b = api.CreateFrame("Button", nil, self.content)
    b:SetSize(width, QUEST_H)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", b, "LEFT", 4, 0)
    b.label:SetWidth(width - QUEST_RIGHT - 2 * (CONTROL + 4) - 8)
    b.label:SetJustifyH("LEFT")
    b.label:SetWordWrap(false)
    b.right = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.right:SetPoint("RIGHT", b, "RIGHT", -2 * (CONTROL + 4), 0)
    b.right:SetWidth(QUEST_RIGHT)
    b.right:SetJustifyH("RIGHT")
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b:SetScript("OnLeave", function() api.HideTooltip() end)
    control(b, "abandon"):SetPoint("RIGHT", b, "RIGHT", 0, 0)
    control(b, "keep"):SetPoint("RIGHT", b, "RIGHT", -(CONTROL + 4), 0)
    return b
  end)
end

local function wire(c, spec, texture)
  c:SetShown(spec ~= nil)
  if not spec then return end
  c.icon:SetTexture(texture)
  c:SetScript("OnEnter", function(f) api.ShowTextTooltip(f, { spec.tooltip }) end)
  c:SetScript("OnClick", function() run(spec) end)
end

local function placeQuest(self, row, y)
  local q, b = row.quest, questButton(self)
  b:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -y)
  b.label:SetText(q.text .. (q.status ~= "" and ("  |cff9d9d9d" .. q.status .. "|r") or ""))
  local c = DIFFICULTY[q.difficulty] or { 1, 1, 1 }
  b.label:SetTextColor(c[1], c[2], c[3])
  b.right:SetText(q.right)
  b:SetScript("OnEnter", function(f) api.ShowTextTooltip(f, q.tooltip) end)
  b:SetScript("OnClick", function()
    if q.uiMapId then ns.CombatQueue:Run(function() api.OpenWorldMap(q.uiMapId) end) end
  end)
  wire(b.keep, q.keep, q.keep and q.keep.on and KEPT or NOT_KEPT)
  wire(b.abandon, q.abandon, ABANDON)
end

local function placeToggle(self, row, y)
  local b = pool(self, "toggle", function()
    local t = api.CreateFrame("Button", nil, self.content)
    t:SetSize(self.width or INNER, 20)
    t.label = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t.label:SetPoint("LEFT", t, "LEFT", 0, 0)
    t.label:SetJustifyH("LEFT")
    t:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    return t
  end)
  b:SetPoint("TOPLEFT", self.content, "TOPLEFT", 0, -y)
  b.label:SetText((row.toggle.open and "[-] " or "[+] ") .. row.text)
  b:SetScript("OnClick", function() run(row.toggle) end)
end

-- Places one row at `y` below the content's top.
local function place(self, row, y)
  local content = self.content
  if row.kind == "spell" then return placeSpell(self, row, y) end
  if row.kind == "quest" then return placeQuest(self, row, y) end
  if row.kind == "toggle" then return placeToggle(self, row, y) end
  if row.kind == "search" then return placeSearch(self, row, y) end
  if row.kind == "heading" or row.kind == "line" then
    local s = fontString(self, row.kind, row.kind == "heading" and "GameFontNormal" or "GameFontHighlight")
    s:SetText(row.text)
    s:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
  elseif row.kind == "actions" then
    local x = 0
    for i, a in ipairs(row.actions) do
      local b = button(self)
      local w = row.widths and row.widths[i] or BUTTON_W - 6
      b:SetSize(w, BUTTON_H)
      b:SetText(a.label)
      b:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
      x = x + w + 6
      b:SetScript("OnClick", function() run(a) end)
    end
  elseif row.kind == "input" then
    local a = row.action
    local label = fontString(self, "label", "GameFontNormal")
    label:SetText(a.input.label)
    label:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(y + 5))
    local box = pool(self, "input", function()
      local e = api.CreateFrame("EditBox", nil, content, "InputBoxTemplate")
      e:SetAutoFocus(false)
      return e
    end)
    local width = a.input.text and 300 or 80
    box:SetSize(width, 20)
    box:SetNumeric(not a.input.text)
    box:SetMaxLetters(a.input.text and 200 or 0)
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 90, -(y + 1))
    box:SetText(a.input.value or "")
    local b = button(self)
    b:SetText(a.label)
    b:SetPoint("TOPLEFT", content, "TOPLEFT", 96 + width + 10, -y)
    local function go()
      box:ClearFocus()
      run(a, box:GetText())
    end
    b:SetScript("OnClick", go)
    box:SetScript("OnEnterPressed", go)
    box:SetScript("OnEscapePressed", function(e) e:ClearFocus() end)
  elseif row.kind == "choice" then
    local c = row.choice
    local label = fontString(self, "label", "GameFontNormal")
    label:SetText(c.label)
    label:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(y + 7))
    local key = {}
    for i, choice in ipairs(c.choices) do key[i] = choice.value end
    key = table.concat(key, ",")
    self.choiceValue, self.choiceAction = c.value, c.action
    if self.choiceKey ~= key then
      if self.dropdown then self.dropdown:Hide() end
      self.dropdown = api.RadioDropdown(content, c.choices, function(value) return self.choiceValue == value end,
        function(value)
          if self.choiceAction then run(self.choiceAction, value) else ns.Facade.Window:ShowKind(value) end
        end)
      self.dropdown:SetWidth(220)
      self.choiceKey = key
    end
    self.dropdown:GenerateMenu()
    self.dropdown:ClearAllPoints()
    self.dropdown:SetPoint("TOPLEFT", content, "TOPLEFT", 60, -y)
    self.dropdown:Show()
  end
end

local function savePosition(frame)
  local point, _, relativePoint, x, y = frame:GetPoint()
  ns.Settings:Remember("window", { point = point, relativePoint = relativePoint, x = x, y = y })
end

local function tabRow(self)
  self.tabs = {}
  for i, tab in ipairs(ns.WindowModels.TABS) do
    local b = api.CreateFrame("Button", nil, self.frame, "UIPanelButtonTemplate")
    b:SetSize(74, 22)
    b:SetPoint("TOPLEFT", INSET + (i - 1) * 76, -38)
    b:SetText(tab.label)
    b:SetScript("OnClick", function() ns.Facade.Window:Open(tab.id) end)
    self.tabs[tab.id] = b
  end
end

function WindowView:Build()
  if self.frame then return self.frame end
  local frame = api.CreateFrame("Frame", "TauracleWindow", api.Global("UIParent"), "BackdropTemplate")
  frame:Hide()
  frame:SetSize(WIDTH, 200)
  frame:SetFrameStrata("HIGH")
  frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 } })
  frame:SetBackdropColor(0.05, 0.05, 0.05, 0.92)
  local saved = ns.Settings:Remembered("window")
  if type(saved) == "table" and saved.point then
    frame:SetPoint(saved.point, api.Global("UIParent"), saved.relativePoint or saved.point, saved.x or 0, saved.y or 0)
  else
    frame:SetPoint("CENTER")
  end
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f) f:StartMoving() end)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    savePosition(f)
  end)
  frame:SetScript("OnShow", function(f) if ns.Arrow then ns.Arrow:Cover(true, f) end end)
  frame:SetScript("OnHide", function()
    if ns.Arrow then ns.Arrow:Cover(false) end
    if self.menu and self.menu.frame:IsShown() then
      self.menu.frame:Hide()
      ns.Facade.Options:ResetTarget()
    end
    ns.Facade.Window:Closed()
  end)
  api.CloseOnEscape("TauracleWindow")
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -14)
  title:SetText("Tauracle")
  local close = api.CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() ns.Facade.Window:Hide() end)
  local scroll = api.CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", INSET, -TOP)
  scroll:SetWidth(INNER)
  local content = api.CreateFrame("Frame", nil, scroll)
  content:SetSize(INNER, 1)
  scroll:SetScrollChild(content)
  self.frame, self.scroll, self.content, self.pools = frame, scroll, content, {}
  tabRow(self)
  return frame
end

local function measure(self)
  local probe = self.probe
  if not probe then
    probe = self.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    probe:SetWidth(self.width or INNER)
    probe:SetWordWrap(true)
    probe:Hide()
    self.probe = probe
  end
  return function(text)
    probe:SetText(text)
    return probe:GetStringHeight() or 12
  end
end

-- A label's width in the button font, measured on a hidden probe.
local function labelWidth(self)
  local probe = self.labelProbe
  if not probe then
    probe = self.content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    probe:SetWordWrap(false)
    probe:Hide()
    self.labelProbe = probe
  end
  return function(label)
    probe:SetText(label)
    return probe:GetStringWidth() or 0
  end
end

local function rowsOf(self, sections) return WindowView.Rows(sections, labelWidth(self), self.width or INNER) end

-- Places the rows of `sections` down `canvas.content` and returns their height.
local function drawRows(canvas, rows)
  local y, height = 0, measure(canvas)
  for _, row in ipairs(rows) do
    place(canvas, row, y)
    y = y + WindowView.RowHeight(row, height)
  end
  canvas.content:SetHeight(math.max(y, 1))
  return y
end

--- Draws `sections` (headings, lines, spell rows and the search box) down any frame: `canvas` is { content, width,
--- onFilter? = fn(text) }, given a pool of its own here. The spellbook's page draws the window's spell list so.
--- Keeps the search box's focus through the redraw. Returns the height drawn.
function WindowView.Draw(canvas, sections)
  canvas.pools = canvas.pools or {}
  local search = canvas.pools.search and canvas.pools.search[1]
  local searching = search and search:HasFocus()
  hideAll(canvas)
  local y = drawRows(canvas, rowsOf(canvas, sections))
  if searching and search:IsShown() then search:SetFocus() end
  return y
end

local function size(self, contentHeight)
  local s = ns.Dialog.Size(contentHeight, api.ScreenHeight(), TOP + BOTTOM)
  self.scroll:SetHeight(s.view)
  local bar = self.scroll.ScrollBar
  if type(bar) == "table" then bar:SetShown(s.scroll) end
  self.frame:SetHeight(s.height)
  return s
end

local function settings(self, shown)
  local gui, dialog, registry = api.Library("AceGUI-3.0"), api.Library("AceConfigDialog-3.0"), api.Library("AceConfigRegistry-3.0")
  if not (gui and dialog and registry) then return false end
  if not shown then
    if self.menu and self.menu.frame:IsShown() then
      self.menu.frame:Hide()
      ns.Facade.Options:ResetTarget()
    end
    return true
  end
  local s = ns.Dialog.Size(math.huge, api.ScreenHeight(), TOP + BOTTOM)
  if not s.scroll then s = ns.Dialog.Size(480, nil, TOP + BOTTOM) end
  if not self.menu then
    self.menu = gui:Create("SimpleGroup")
    self.menu.noAutoHeight = true
    self.menu:SetLayout("Fill")
    self.menu.frame:SetParent(self.frame)
    self.menu.frame:SetFrameStrata(self.frame:GetFrameStrata())
    self.menu.frame:SetFrameLevel(self.frame:GetFrameLevel() + 5)
    registry.RegisterCallback(WindowView, "ConfigTableChange", function(_, app)
      if app == APP and self.menu.frame:IsShown() then dialog:Open(APP, self.menu) end
    end)
  end
  self.menu.frame:ClearAllPoints()
  self.menu.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", INSET, -TOP)
  self.menu:SetWidth(WIDTH - 2 * INSET)
  self.menu:SetHeight(s.view)
  self.menu.frame:Show()
  self.frame:SetHeight(s.height)
  dialog:Open(APP, self.menu)
  return true
end

function WindowView:Show(tab, sections)
  self:Build()
  for id, b in pairs(self.tabs) do b:SetEnabled(id ~= tab) end
  -- The search box keeps the keyboard through the redraw its typing asks for.
  local search = self.pools.search and self.pools.search[1]
  local searching = search and search:HasFocus()
  hideAll(self)
  if self.dropdown then self.dropdown:Hide() end
  local onSettings = tab == "settings" and settings(self, true)
  if not onSettings then settings(self, false) end
  self.scroll:SetShown(not onSettings)
  if not onSettings then
    local rows = rowsOf(self, sections)
    if tab == "settings" then rows = rowsOf(self, { { title = "Settings", lines = { "The menu needs AceConfig-3.0, which did not load. Open it from the game's AddOns settings." } } }) end
    size(self, drawRows(self, rows))
    if searching and search:IsShown() then search:SetFocus() end
  end
  self.frame:Show()
end

function WindowView:Typing()
  local inputs = self.pools and self.pools.input
  for i = 1, inputs and inputs.used or 0 do
    if inputs[i]:HasFocus() then return true end
  end
  return false
end

function WindowView:Hide()
  if not self.frame then return end
  settings(self, false)
  self.frame:Hide()
end

ns.WindowView = WindowView
ns.Boot:Step("Display\\Window.lua")
