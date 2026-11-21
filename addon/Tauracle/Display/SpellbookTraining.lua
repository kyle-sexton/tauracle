-- The game's spellbook, Tauracle's side of it: a "What can I train?" tab beside the category tabs that covers the
-- pages with the window's Training list (Models.SpellbookPage through WindowView.Draw: the same rows, hover, Shift-
-- click and right-click), and a glow on each learned spell no action bar holds. A spellbook without category tabs
-- gets a button that opens the window's Training tab instead. The path taken is journaled (spellbook-training).
-- Every frame is Tauracle's own: nothing is added to the spellbook's tab system and no spell button's script is
-- touched, so the game's own clicks stay as they were.
local _, ns = ...

local api = ns.ClientApi

local HEADER, INSET, SCROLLBAR = 60, 24, 26
local ICON = "Interface\\Icons\\INV_Misc_Book_11"
local GLOW = "Interface\\Buttons\\CheckButtonHilight"

local View = { badges = setmetatable({}, { __mode = "k" }) }

local function training() return ns.Facade.Training end
local function on() return ns.Features:IsOn("spellbookTraining") end

-- The glow over each spell entry the bars lack; a pooled entry re-used for another spell loses it.
function View:Mark()
  if not self.book then return end
  local missing = on() and ns.TrainingSpellbook.NameSet(ns.TrainingSpellbook.Read()) or {}
  for _, item in ipairs(api.SpellBookItems(self.book)) do
    local glow = self.badges[item.button]
    local wanted = item.name ~= nil and missing[item.name] == true and not item.unlearned
    if wanted and not glow then
      glow = item.button:CreateTexture(nil, "OVERLAY")
      glow:SetTexture(GLOW)
      glow:SetBlendMode("ADD")
      glow:SetVertexColor(1, 0.82, 0)
      glow:SetAllPoints(item.button)
      self.badges[item.button] = glow
    end
    if glow then glow:SetShown(wanted) end
  end
end

-- The page: drawn only while its tab is chosen and the spellbook shown.
function View:Draw()
  if not (self.root and self.active) then return end
  local width = math.max(300, (self.root:GetWidth() or 0) - 2 * INSET - SCROLLBAR)
  if self.canvas.width ~= width then
    for _, p in pairs(self.canvas.pools or {}) do
      for i = 1, #p do p[i]:Hide() end
    end
    self.canvas.pools, self.canvas.probe = {}, nil
    self.canvas.width = width
    self.canvas.content:SetWidth(width)
    self.scroll:SetWidth(width)
  end
  local t = training()
  local list = t and t:List(nil, self.filter) or { groups = {} }
  ns.WindowView.Draw(self.canvas, ns.WindowModels.SpellbookPage(list, ns.TrainingSpellbook.Read()))
end

-- Shows the page or the native one: the page leaves when the player picks a category tab, searches the book, or
-- the book closes.
function View:Sync()
  if not self.root then return end
  local shown = self.book:IsVisible() and on()
  self.launcher:SetShown(shown)
  if shown then
    local state = api.SpellBookState(self.book)
    if self.active and (state.tab ~= self.tab or state.searching) then self.active = false end
    if state.beside and self.beside ~= state.beside then
      self.beside = state.beside
      self.launcher:ClearAllPoints()
      self.launcher:SetPoint("LEFT", state.beside, "RIGHT", 8, 0)
    end
  else
    self.active = false
  end
  if self.active then self.launcher:LockHighlight() else self.launcher:UnlockHighlight() end
  local was = self.root:IsShown()
  self.root:SetShown(self.active == true)
  if self.active and not was then self:Draw() end
end

local function tooltip(owner, title, line)
  local tip = api.Global("GameTooltip")
  if not tip then return end
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  tip:SetText(title)
  tip:AddLine(line, 0.8, 0.8, 0.8, true)
  tip:Show()
end

function View:BuildTab()
  local book = self.book
  local launcher = api.CreateFrame("Button", "TauracleSpellbookTab", book)
  launcher:SetSize(32, 32)
  launcher:SetNormalTexture(ICON)
  launcher:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  launcher:SetFrameLevel(book:GetFrameLevel() + 40)
  launcher:SetScript("OnClick", function()
    self.active = not self.active
    if self.active then self.tab = api.SpellBookState(book).tab end
    self:Sync()
  end)
  launcher:SetScript("OnEnter", function(f) tooltip(f, "What can I train?", "Tauracle's Training list, here in the spellbook.") end)
  launcher:SetScript("OnLeave", function() api.HideTooltip() end)
  -- Checked a few times a second while the book shows: a category tab chosen or the search box used hands the book
  -- back, and WhatsTraining's own tab, placed a frame after the book opens, moves this one beside it.
  local since = 0
  launcher:SetScript("OnUpdate", function(_, elapsed)
    since = since + elapsed
    if since < 0.2 then return end
    since = 0
    self:Sync()
  end)
  self.launcher = launcher

  -- An opaque cover over the pages that takes the mouse, so the spell buttons under it get no clicks.
  local root = api.CreateFrame("Frame", "TauracleSpellbookPage", book)
  root:SetPoint("TOPLEFT", book, "TOPLEFT", 0, -HEADER)
  root:SetPoint("BOTTOMRIGHT", book, "BOTTOMRIGHT", 0, 0)
  root:SetFrameLevel(book:GetFrameLevel() + 30)
  root:EnableMouse(true)
  root:EnableMouseWheel(true)
  local ground = root:CreateTexture(nil, "BACKGROUND")
  ground:SetAllPoints(root)
  ground:SetColorTexture(0.05, 0.05, 0.05, 0.96)
  local scroll = api.CreateFrame("ScrollFrame", nil, root, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", root, "TOPLEFT", INSET, -INSET / 2)
  scroll:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", INSET, INSET)
  local content = api.CreateFrame("Frame", nil, scroll)
  content:SetSize(300, 1)
  scroll:SetScrollChild(content)
  self.root, self.scroll = root, scroll
  self.canvas = { content = content, onFilter = function(text)
    self.filter = text
    self:Draw()
  end }
  root:SetScript("OnSizeChanged", function() self:Draw() end)
  root:Hide()
end

function View:BuildButton()
  local b = api.CreateFrame("Button", "TauracleSpellbookButton", self.book, "UIPanelButtonTemplate")
  b:SetSize(140, 22)
  b:SetPoint("TOPRIGHT", self.book, "TOPRIGHT", -40, -30)
  b:SetText("What can I train?")
  b:SetScript("OnClick", function() ns.Facade.Window:Open("training") end)
  b:SetScript("OnEnter", function(f) tooltip(f, "What can I train?", "Opens Tauracle's window on its Training tab.") end)
  b:SetScript("OnLeave", function() api.HideTooltip() end)
  self.button = b
end

-- Builds the path the book allows the first time it applies; switching the setting shows or hides it.
function View:Attach()
  local book, paged = api.SpellBook()
  self.book = book
  local path = ns.TrainingSpellbook.Path({ on = on(), book = book ~= nil, paged = paged })
  ns.Journal:AppendChanged("spellbook-training", path, { path = path }, path)
  if path == "tab" and not self.root then
    self:BuildTab()
    api.OnSpellBookChange(book, function()
      self:Sync()
      self:Mark()
    end, self)
  elseif path == "button" and not self.button then
    self:BuildButton()
  end
  if self.button then self.button:SetShown(path == "button") end
  self:Sync()
  self:Mark()
end

-- Bars and spells change in bursts (a drag, a new rank): one redraw per burst.
local queued = false
local function changed()
  if queued then return end
  queued = true
  api.After(0.2, function()
    queued = false
    View:Mark()
    if View.root and View.root:IsShown() then View:Draw() end
    local window = ns.Facade.Window
    if window and window.tab == "training" then window:Refresh() end
  end)
end

ns.Events:On("PLAYER_LOGIN", function()
  api.OnSpellBookLoaded(function() ns.CombatQueue:Run(function() View:Attach() end) end)
end)
ns.Events:On("ACTIONBAR_SLOT_CHANGED", changed)
ns.Events:On("SPELLS_CHANGED", changed)
ns.Features:OnChange("training.ignored", changed)
ns.Features:OnChange("spellbookTraining", function()
  if View.book ~= nil or api.SpellBook() then ns.CombatQueue:Run(function() View:Attach() end) end
end)

ns.SpellbookTraining = View
ns.Boot:Step("Display\\SpellbookTraining.lua")
