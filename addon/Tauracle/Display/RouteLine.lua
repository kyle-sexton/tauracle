-- The step frame: the route's current step on one compact line ("107 · Accept Betrayal from Within · 1500 xp", with the
-- live count of each open kill or collect objective), the travel leg, a stop's reason or the route's note and the first
-- warning as short lines under it only when they apply, as RestedXP's step frame. Hovering opens a panel under it with
-- the guide's full text, why each of the step's accepts is closed, the next steps, Skip step (the Now tab's skip,
-- Features/Route/Choices.lua) and a gear for the Settings tab.
-- New steps wait for combat to end and only the latest is drawn then; objective counts repaint at once. The frame is
-- dragged (unless locked) and its place kept in the settings store, as the window's; the route arrow sits under it.
-- View = { text, where? (the guide's point), careful? = string[], travel? = the leg before the step, aim? = where the arrow
-- aims when not at the guide's point (Route:Aim), aimBrief? = its short form for the compact line }; nil hides the frame.
-- The dangerous mob near the player or the step (Features/Survival/Dangers.lua, RouteLine:SetDanger) takes the warning's
-- line, dimmed.
local _, ns = ...

local api = ns.ClientApi

local RouteLine = { WIDTH = 400, NEXT = 3, TOP = -110, ALSO = 100, placed = {} }

local DOT = " \194\183 "
local GOLD, DIM, WARN = "|cffffd100", "|cff9d9d9d", "|cffff8040"

function RouteLine.Text(view)
  local lines = {}
  for _, warning in ipairs(view.careful or {}) do lines[#lines + 1] = "Careful: " .. warning end
  if view.travel then lines[#lines + 1] = "First: " .. view.travel end
  lines[#lines + 1] = "Route: " .. view.text .. (view.where and (" (" .. view.where .. ")") or "")
  return table.concat(lines, "\n")
end

function RouteLine.Short(text, max)
  if not text or #text <= max then return text end
  local cut = max - 3
  while cut > 1 and string.byte(text, cut + 1) and string.byte(text, cut + 1) >= 128 and string.byte(text, cut + 1) < 192 do
    cut = cut - 1
  end
  return (string.gsub(string.sub(text, 1, cut), "%s+$", "")) .. "..."
end

function RouteLine.Progress(text, done, need)
  local count = string.format("%d/%d", done or 0, need or 0)
  local name = text and string.gsub(string.gsub(text, ":?%s*%d+%s*/%s*%d+%s*$", ""), "^%s*%d+%s*/%s*%d+%s*", "")
  name = name and string.gsub(name, "%s+[Ss]lain$", "")
  if not name or name == "" then return count end
  return name .. " " .. count
end

function RouteLine.AlsoLine(also, look, max)
  local text, done, need = look.progress(also.questId, also.objective or 1)
  local count = need and RouteLine.Progress(text, done, need)
  local words = max and RouteLine.Short(also.text, max - (count and #count + 3 or 0)) or also.text
  return "Also: " .. words .. (count and (DOT .. count) or "")
end

local function why(q, look)
  local wait = look.waits(q)
  if not wait then return nil end
  local function name(id) return look.name(id) or ("quest " .. id) end
  local function other(id, how) return ns.RoutePort.Before(name(q), name(id), how) end
  if wait.took then return name(q) .. " is closed: you took " .. other(wait.took, "took") end
  if look.inLog(wait.needs) then return name(q) .. " opens after you turn in " .. other(wait.needs) end
  return name(q) .. " needs " .. other(wait.needs) .. " first"
end

local function firstSentence(text)
  return text and (string.match(text, "^(.-[%.!?])%s") or text)
end

--- What the frame shows for a step: { number (none for an inserted stop), label? (an inserted stop's), action, xp?, more (other open actions), progress = string[], brief =
--- string[] (the same counts with each name's last word when there are several), why = string[], reason? (the one the
--- compact frame shows: a stop's own or the route's note; a closed accept's only on a step with nothing open), careful = string[],
--- travel?, aim?, aimBrief?, full, where?, sources = string[] (where each open objective's item comes from), sourceBrief?
--- (its short form, when one objective is open) }. A step whose action is the guide's text and which has open objectives is
--- named by their quest instead (the guide's full text stays in the hover). `view` is the step's Route:View; `look` answers
--- status(element) (RoutePort.Element), xp(questId), name(questId), waits(questId), inLog(questId), objectives(questId) (how
--- many), progress(questId, i) (text, done, need) and, optionally, source(questId, i) ({ text, brief }, or nil);
--- `waiting` are the accepts passed on the way and `note` the route's note on the
--- step (Route:Current), shown with the reasons, after a training stop's or class quest's own `reason`.
function RouteLine.Describe(step, view, look, waiting, note)
  local model = { number = step.variant ~= "inserted" and step.index or nil, label = step.label, careful = view.careful or {}, travel = view.travel, leg = view.leg, aim = view.aim,
    aimBrief = view.aimBrief, full = view.text, where = view.where, progress = {}, brief = {}, why = {}, more = 0, sources = {} }
  local blocked, seenObjective, objectiveQuest, briefs, open, xpQuests, dangers = {}, {}, nil, {}, false, {}, {}
  for _, e in ipairs(step.elements or {}) do
    local status = look.status(e)
    local held = status == "unfinished" and e.kind == "turnin"
    open = open or status == "open" or held
    if (status == "open" or held) and e.text then
      if model.action then
        model.more = model.more + 1
      else
        model.start = e.kind == "accept" and look.start and look.start(e.questId, step) or nil
        model.action = model.start or string.gsub(e.text, " %(%d+ xp%)$", "")
        if held and view.finish and view.finish[e.questId] then model.action = ns.RoutePort.FinishText(model.action) end
      end
      local back = e.kind == "accept" and e.questId and look.held and look.held(e.questId)
      if back then
        dangers[#dangers + 1] = string.format("Take %s now, do it %s", look.name(e.questId) or "it",
          type(back) == "number" and ("at level " .. back .. ": too dangerous before") or "only with help")
      end
      -- The step's experience is every open quest's, each quest once.
      local key = e.questId or e
      if not xpQuests[key] then
        xpQuests[key] = true
        local xp = (e.kind == "accept" or e.kind == "turnin") and e.questId and look.xp(e.questId)
        xp = xp or tonumber(string.match(e.text, " %((%d+) xp%)$"))
        if xp then model.xp = (model.xp or 0) + xp end
      end
    elseif status == "unavailable" then
      blocked[#blocked + 1] = e
    end
    if status == "open" and e.kind == "complete" and e.item then
      objectiveQuest = objectiveQuest or e.questId
    elseif ((status == "open" and e.kind == "complete") or held) and e.questId then
      local first, last = e.objective or 1, e.objective or look.objectives(e.questId)
      for i = first, last do
        local key = e.questId .. ":" .. i
        local text, done, need = look.progress(e.questId, i)
        if not seenObjective[key] and need and need > 0 and (done or 0) < need then
          model.progress[#model.progress + 1] = RouteLine.Progress(text, done, need)
          objectiveQuest = objectiveQuest or e.questId
          local source = look.source and look.source(e.questId, i)
          if source then model.sources[#model.sources + 1] = source.text end
          briefs[#model.progress] = source and source.brief
        end
        seenObjective[key] = true
      end
    end
  end
  -- A stop with no text of its own is its reason; the view's text adds the notes, which follow as reasons.
  model.action = model.action or (objectiveQuest and look.name(objectiveQuest)) or firstSentence(step.text) or step.reason or view.text
  model.xp, model.zone = step.xp or model.xp, step.zone
  if #model.progress == 1 then model.sourceBrief = briefs[1] or nil end
  for _, p in ipairs(model.progress) do
    model.brief[#model.brief + 1] = #model.progress > 1 and (string.match(p, "(%S+ %d+/%d+)$") or p) or p
  end
  -- A stop whose reason is all it says has the reason as its line already.
  if step.reason and step.reason ~= model.action then model.why[1] = step.reason end
  for _, line in ipairs(dangers) do model.why[#model.why + 1] = line end
  model.why[#model.why + 1] = view.how
  for _, line in ipairs(step.notes or {}) do model.why[#model.why + 1] = line end
  model.reason = model.why[1]
  local seen = {}
  for _, list in ipairs({ blocked, waiting or {} }) do
    for _, e in ipairs(list) do
      -- Each reason once: quests of one name wait on the same quest.
      local reason = e.questId and not seen[e.questId] and why(e.questId, look)
      if e.questId then seen[e.questId] = true end
      if reason and not seen[reason] and reason ~= step.reason then model.why[#model.why + 1], seen[reason] = reason, true end
    end
  end
  -- A closed accept is never what to do now while the step has something open (a step is shown only then), so its
  -- reason waits in the hover; the frame's line is the stop's reason or the route's note.
  if not open then model.reason = model.reason or model.why[1] end
  if note then
    model.why[#model.why + 1] = note
    model.reason = model.reason or note
  end
  return model
end

function RouteLine.Plain(view)
  return { action = view.text, careful = view.careful or {}, travel = view.travel, leg = view.leg, aim = view.aim, aimBrief = view.aimBrief,
    full = view.text, where = view.where, progress = {}, brief = {}, why = {}, more = 0, sources = {} }
end

local GUIDE_NAME = 20

--- The label of an upcoming step from another guide than `from`: "<short guide name> #<index>" (the Realign line's
--- naming), nil for a step of the same guide, an inserted stop or one with no guide name.
function RouteLine.GuideTag(step, from)
  if step.variant == "inserted" or not step.index or not step.guide or step.guide == from then return nil end
  return RouteLine.Short(step.guide, GUIDE_NAME) .. " #" .. step.index
end

local function tag(model)
  if model.guideTag then return model.guideTag end
  if model.number then return model.number end
  local label, action = model.label, model.action or ""
  if label and string.lower(string.sub(action, 1, #label)) ~= string.lower(label) then return label end
  return nil
end

function RouteLine.Headline(model, plain)
  local parts = { RouteLine.Short(model.action, model.start and 80 or 56) }
  local lead = tag(model)
  if lead then parts[1] = (plain and lead or (GOLD .. lead .. "|r")) .. DOT .. parts[1] end
  if model.xp then parts[#parts + 1] = model.xp .. " xp" end
  if model.zone then parts[#parts + 1] = model.zone end
  for _, p in ipairs(model.brief or model.progress) do parts[#parts + 1] = p end
  if model.sourceBrief then parts[#parts + 1] = model.sourceBrief end
  local line = table.concat(parts, DOT)
  if model.more > 0 then line = line .. " +" .. model.more .. (model.more == 1 and " more action" or " more actions") end
  return line
end

--- The arrow's label for the step: "Step 107", an inserted stop's label ("Train"), or nil. A travel leg's target
--- names itself (Display/Arrow.lua Label).
function RouteLine.ArrowLabel(model)
  if model.number then return "Step " .. model.number end
  return model.label
end

local function otherWarnings(model)
  if not model.danger then return model.careful end
  local out = {}
  for _, c in ipairs(model.careful) do
    if not string.find(c, model.danger.name, 1, true) then out[#out + 1] = c end
  end
  return out
end

local function dangerLine(text) return WARN .. "Careful:|r " .. DIM .. text .. "|r" end

--- The compact frame's text: the headline, then the travel leg, the arrow's aim (its short form), the model's `reason`
--- (dimmed), the flight master near whose path the character lacks (`nearby`: Flights.NearLine), the class quest left for
--- later (`later`, dimmed: RoutePort.Later) and the first warning, each one short line, only when there is one. A dangerous mob near
--- (model.danger = { name, text }) is the warning then, dimmed, with the step's other warnings counted after it.
function RouteLine.Compact(model)
  local lines = { RouteLine.Headline(model) }
  if model.travel then lines[#lines + 1] = GOLD .. "First:|r " .. RouteLine.Short(model.travel, 60) end
  local aim = model.aimBrief or model.aim
  if aim then lines[#lines + 1] = GOLD .. "Arrow:|r " .. RouteLine.Short(string.gsub(aim, "^Arrow: ", ""), 64) end
  if model.nearby then lines[#lines + 1] = RouteLine.Short(model.nearby, 70) end
  if model.reason then lines[#lines + 1] = DIM .. RouteLine.Short(model.reason, 70) .. "|r" end
  if model.later then lines[#lines + 1] = DIM .. RouteLine.Short(model.later, 70) .. "|r" end
  if model.also then lines[#lines + 1] = DIM .. model.also .. "|r" end
  local others = otherWarnings(model)
  if model.danger then
    lines[#lines + 1] = dangerLine(RouteLine.Short(model.danger.text, 56)) .. (#others > 0 and (" (+" .. #others .. ")") or "")
  elseif model.careful[1] then
    local extra = #model.careful > 1 and (" (+" .. (#model.careful - 1) .. ")") or ""
    lines[#lines + 1] = WARN .. "Careful:|r " .. RouteLine.Short(model.careful[1], 56) .. extra
  end
  return table.concat(lines, "\n")
end

--- The hover panel's text: the guide's full text and place, every warning, the travel leg, the arrow's aim, where each
--- open objective's item comes from, every reason the full text does not already say, the class quest left for later, and the headlines of the next steps.
function RouteLine.Detail(model, upcoming)
  local where = model.where and ((model.aim and "guide point " or "") .. model.where)
  local lines = { model.full .. (where and (" (" .. where .. ")") or "") }
  if model.danger and #otherWarnings(model) == #model.careful then lines[#lines + 1] = dangerLine(model.danger.text) end
  for _, c in ipairs(model.careful) do lines[#lines + 1] = WARN .. "Careful:|r " .. c end
  if model.travel then lines[#lines + 1] = GOLD .. "First:|r " .. model.travel end
  if model.aim then lines[#lines + 1] = GOLD .. "Arrow:|r " .. string.gsub(model.aim, "^Arrow: ", "") end
  for _, s in ipairs(model.sources or {}) do lines[#lines + 1] = GOLD .. "Where:|r " .. s end
  -- The first line (Route:View's text) already holds the step's reasons and note it joins in; only the rest follow.
  for _, w in ipairs(model.why) do
    if not string.find(model.full, w, 1, true) then lines[#lines + 1] = DIM .. w .. "|r" end
  end
  if model.nearby then lines[#lines + 1] = model.nearby end
  if model.later then lines[#lines + 1] = DIM .. model.later .. "|r" end
  if model.alsoFull then lines[#lines + 1] = DIM .. model.alsoFull .. "|r" end
  if model.mode then
    lines[#lines + 1] = DIM .. model.mode .. ": click it to change; Settings, Combat turns auto switching off.|r"
  end
  if upcoming and #upcoming > 0 then
    lines[#lines + 1] = GOLD .. "Next|r"
    for _, m in ipairs(upcoming) do lines[#lines + 1] = DIM .. RouteLine.Headline(m, true) .. "|r" end
  end
  return table.concat(lines, "\n")
end

local function lookFor(ctx, st)
  return {
    status = function(e) return ns.RoutePort.Element(e, ctx, st) end,
    xp = function(q)
      local quests = ns.Facade.Quests
      if not (quests and ns.Features:IsOn("questXp")) then return nil end
      local xp = quests:Xp(q, ctx.level)
      return xp and xp > 0 and xp or nil
    end,
    name = function(q)
      local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
      return answer and answer.value and answer.value.name
    end,
    start = function(q, step)
      local answer = ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
      local item = answer and answer.value and answer.value.startItem
      return item and ns.RoutePort.StartText(item, item.id and api.ItemCount(item.id) > 0, step, q)
    end,
    waits = function(q) return st.Waits and st:Waits(q) end,
    held = function(q) return st.Held and st:Held(q) end,
    inLog = function(q) return st:InLog(q) end,
    objectives = function(q) return #api.QuestObjectives(q) end,
    progress = function(q, i) return api.QuestObjectiveProgress(q, i) end,
    source = function(q, i)
      local where = ns.QuestObjectives and ns.QuestObjectives.Where
      local answer = where and ns.Sources and ns.Sources:Ask("QuestSource", "Quest", q)
      local o = answer and answer.value and answer.value.objectives and answer.value.objectives[i]
      local found = o and where(o, api.PlayerMapPosition())
      return found and { text = (o.name or "?") .. ": " .. found.text, brief = found.brief } or nil
    end,
  }
end

local MODE_H = 12

local BACKDROP = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 } }

local function leave()
  local f, d = RouteLine.frame, RouteLine.detail
  if (f and f:IsMouseOver()) or (d and d:IsShown() and d:IsMouseOver()) then return end
  RouteLine:Expand(false)
end

local function savePosition(frame)
  local point, _, relativePoint, x, y = frame:GetPoint()
  if ns.Settings.adapter then ns.Settings:Remember("stepFrame", { point = point, relativePoint = relativePoint, x = x, y = y }) end
end

function RouteLine.DefaultRect()
  return { left = -RouteLine.WIDTH / 2, right = RouteLine.WIDTH / 2, top = RouteLine.TOP }
end

function RouteLine:Rect(parent)
  local f = self.frame
  local left, right, top = f and f:GetLeft(), f and f:GetRight(), f and f:GetTop()
  local w, h = parent and parent.GetWidth and parent:GetWidth(), parent and parent.GetHeight and parent:GetHeight()
  if not (left and right and top and w and h) then return RouteLine.DefaultRect() end
  return { left = left - w / 2, right = right - w / 2, top = top - h }
end

function RouteLine:OnPlace(fn) self.placed[#self.placed + 1] = fn end

function RouteLine:Placed()
  for _, fn in ipairs(self.placed) do fn() end
end

local function build()
  local parent = api.Global("UIParent")
  local frame = api.CreateFrame("Frame", "TauracleRouteLine", parent, "BackdropTemplate")
  frame:SetSize(RouteLine.WIDTH, 24)
  local saved = ns.Settings:Remembered("stepFrame")
  if type(saved) == "table" and saved.point then
    frame:ClearAllPoints()
    frame:SetPoint(saved.point, parent, saved.relativePoint or saved.point, saved.x or 0, saved.y or 0)
  elseif not frame:IsUserPlaced() then
    frame:SetPoint("TOP", parent, "TOP", 0, RouteLine.TOP)
  end
  frame:SetBackdrop(BACKDROP)
  frame:SetBackdropColor(0, 0, 0, 0.6)
  frame:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", function(f)
    if not ns.Features:IsOn("stepFrameLocked") then f:StartMoving() end
  end)
  frame:SetScript("OnDragStop", function(f)
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    savePosition(f)
    RouteLine:Placed()
  end)
  frame:SetScript("OnEnter", function() RouteLine:Expand(true) end)
  frame:SetScript("OnLeave", leave)
  frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  frame.text:SetPoint("TOP", frame, "TOP", 0, -6)
  frame.text:SetWidth(RouteLine.WIDTH - 16)
  frame.text:SetJustifyH("CENTER")
  return frame
end

local function buildMode(frame)
  local b = api.CreateFrame("Button", nil, frame)
  b:SetHeight(MODE_H)
  b:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 4)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
  b:SetScript("OnClick", api.Protect("RouteLine.Mode", function()
    local context = ns.Facade.Context
    if context then context:NextChoice() end
  end))
  b:SetScript("OnEnter", function() RouteLine:Expand(true) end)
  b:SetScript("OnLeave", leave)
  return b
end

local function buildDetail(frame)
  local d = api.CreateFrame("Frame", nil, frame, "BackdropTemplate")
  d:SetWidth(RouteLine.WIDTH)
  d:SetPoint("TOP", frame, "BOTTOM", 0, 1)
  d:SetFrameStrata("HIGH")
  d:SetBackdrop(BACKDROP)
  d:SetBackdropColor(0.05, 0.05, 0.05, 0.92)
  d:SetBackdropBorderColor(0.4, 0.4, 0.4, 0.8)
  d:EnableMouse(true)
  d:SetScript("OnLeave", leave)
  d.text = d:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  d.text:SetPoint("TOPLEFT", d, "TOPLEFT", 8, -8)
  d.text:SetWidth(RouteLine.WIDTH - 16)
  d.text:SetJustifyH("LEFT")
  d.skip = api.CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  d.skip:SetSize(90, 20)
  d.skip:SetPoint("BOTTOMLEFT", d, "BOTTOMLEFT", 8, 6)
  d.skip:SetText("Skip step")
  d.skip:SetScript("OnClick", api.Protect("RouteLine.Skip", function() RouteLine:Skip() end))
  d.skip:SetScript("OnLeave", leave)
  -- Points the arrow at the flight master the nearby line names (Route:AimNearby), and back at the step.
  d.flight = api.CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  d.flight:SetSize(110, 20)
  d.flight:SetPoint("LEFT", d.skip, "RIGHT", 6, 0)
  d.flight:SetText("Arrow: flight path")
  d.flight:SetScript("OnClick", api.Protect("RouteLine.AimNearby", function()
    local route = ns.Facade.Route
    if route then route:AimNearby() end
  end))
  d.flight:SetScript("OnLeave", leave)
  d.threat = api.CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
  d.threat:SetSize(90, 20)
  d.threat:SetPoint("LEFT", d.flight, "RIGHT", 6, 0)
  d.threat:SetText("Do it now")
  d.threat:SetScript("OnClick", api.Protect("RouteLine.Unhold", function()
    if RouteLine.held and ns.ThreatHolds then ns.ThreatHolds:Override(RouteLine.held) end
  end))
  d.threat:SetScript("OnLeave", leave)
  d.gear = api.CreateFrame("Button", nil, d)
  d.gear:SetSize(20, 20)
  d.gear:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", -8, 6)
  d.gear:SetNormalTexture("Interface\\Icons\\INV_Misc_Gear_01")
  d.gear:SetScript("OnClick", api.Protect("RouteLine.Settings", function()
    local window = ns.Facade.Window
    if window then window:Open("settings") end
  end))
  d.gear:SetScript("OnLeave", leave)
  d:Hide()
  return d
end

function RouteLine:Upcoming(n)
  local route = ns.Facade.Route
  if not (route and self.steps and self.ctx) then return {} end
  local out = {}
  local first = self.inserted and 1 or 2
  local items = ns.RoutePort.Upcoming(self.steps, self.ctx, self.st, n + first - 1)
  local from = self.step and self.step.guide
  if self.inserted and items[1] then from = items[1].step.guide end
  for i = first, #items do
    local step = items[i].step
    local model = RouteLine.Describe(step, route:View(step, self.ctx, self.st, items[i].passed), self.look, items[i].passed)
    model.guideTag = RouteLine.GuideTag(step, from)
    out[#out + 1] = model
  end
  return out
end

function RouteLine:Expand(open)
  self.expanded = open == true
  if not self.expanded then
    if self.detail then self.detail:Hide() end
    return
  end
  if not (self.frame and self.model) then return end
  self.detail = self.detail or buildDetail(self.frame)
  local d = self.detail
  d.text:SetText(RouteLine.Detail(self.model, self:Upcoming(RouteLine.NEXT)))
  d:SetHeight((d.text:GetStringHeight() or 14) + 42)
  if self.step then d.skip:Show() else d.skip:Hide() end
  if self.nearby then d.flight:Show() else d.flight:Hide() end
  if self.held then d.threat:Show() else d.threat:Hide() end
  d:Show()
end

function RouteLine:Skip()
  local route = ns.Facade.Route
  local current = route and route:Current()
  if not (current and ns.RouteChoices and ns.RouteChoices:Skip(current.value)) then return false end
  route.lastId = false
  route:Refresh()
  local window = ns.Facade.Window
  if window then window:Refresh() end
  return true
end

function RouteLine:Paint()
  local frame, view = self.frame, self.view
  if not (frame and view) then return end
  self.model = self.step and RouteLine.Describe(self.step, view, self.look, self.waiting, self.note) or RouteLine.Plain(view)
  self.model.danger, self.model.later, self.model.nearby = self.danger, self.later, self.nearby
  self.model.mode = self.mode
  local also = self.step and self.position and ns.RoutePort.Also(self.steps, self.ctx, self.st, self.position,
    (api.PlayerMapPosition()))
  if also then
    self.model.also = RouteLine.AlsoLine(also, self.look, RouteLine.ALSO)
    self.model.alsoFull = RouteLine.AlsoLine(also, self.look)
  end
  if ns.Arrow then ns.Arrow.stepLabel = RouteLine.ArrowLabel(self.model) end
  frame.text:SetText(RouteLine.Compact(self.model))
  local height = (frame.text:GetStringHeight() or 14) + 12
  if self.mode then
    self.modeButton = self.modeButton or buildMode(frame)
    local b = self.modeButton
    b.text:SetText(DIM .. self.mode .. "|r")
    b:SetWidth((b.text:GetStringWidth() or 100) + 4)
    b:Show()
    height = height + MODE_H
  elseif self.modeButton then
    self.modeButton:Hide()
  end
  frame:SetHeight(height)
end

function RouteLine:SetMode(text)
  if text == self.mode then return end
  self.mode = text
  self:Paint()
end

function RouteLine:SetDanger(danger)
  if (danger and danger.text) == (self.danger and self.danger.text) then return end
  self.danger = danger
  self:Paint()
end

--- Names the flight master near whose path the character lacks (Route:NearbyFlight's line, nil for none) and repaints
--- on a change.
function RouteLine:SetNearby(text)
  if text == self.nearby then return end
  self.nearby = text
  self:Paint()
  if self.expanded then self:Expand(true) end
end

function RouteLine:Render()
  self.queued = false
  local view = self.view
  if not view then
    self.step, self.model = nil, nil
    if ns.Arrow then ns.Arrow.stepLabel = nil end
    if self.frame then self.frame:Hide() end
    self:Placed()
    return
  end
  self.frame = self.frame or build()
  local route, ctx, st = ns.Facade.Route, nil, nil
  if route then
    local _
    _, ctx, st = route:Window()
  end
  local current = ctx and route:Current(ctx, st)
  if current and route:View(current.value, ctx, st, current.waiting, current.note, true).text ~= view.text then current = nil end
  self.ctx, self.st, self.look = ctx, st, ctx and lookFor(ctx, st)
  self.step, self.steps, self.waiting = current and current.value, current and current.steps, current and current.waiting
  self.note, self.inserted = current and current.note, current and current.inserted
  self.position = current and not current.inserted and current.position or nil
  self.later = current and current.later and current.later.text or nil
  self.held = current and current.later and current.later.held and current.later.questId or nil
  self:Paint()
  if not self.combatHidden then self.frame:Show() end
  if self.expanded then self:Expand(true) end
  self:Placed()
end

function RouteLine:Show(view)
  self.view = view
  if self.queued then return end
  self.queued = true
  ns.CombatQueue:Run(function() RouteLine:Render() end)
end

ns.Events:On("ZONE_CHANGED_NEW_AREA", function()
  if RouteLine.step then RouteLine:Paint() end
end)

ns.Events:On("QUEST_LOG_UPDATE", function()
  if RouteLine.repaintQueued or not RouteLine.step then return end
  RouteLine.repaintQueued = true
  api.After(0.3, function()
    RouteLine.repaintQueued = false
    RouteLine:Paint()
  end)
end)

local function holdForCombat(held)
  RouteLine.combatHidden = held
  if ns.Arrow and ns.Arrow.Hold then ns.Arrow:Hold(held) end
  if not RouteLine.frame then return end
  if held then
    RouteLine:Expand(false)
    RouteLine.frame:Hide()
  elseif RouteLine.view then
    RouteLine.frame:Show()
  end
end

ns.Events:On("PLAYER_REGEN_DISABLED", function()
  if ns.Features:IsOn("stepFrameCombatHide") then holdForCombat(true) end
end)
ns.Events:On("PLAYER_REGEN_ENABLED", function()
  if RouteLine.combatHidden then holdForCombat(false) end
end)
ns.Features:OnChange("stepFrameCombatHide", function()
  if RouteLine.combatHidden and not ns.Features:IsOn("stepFrameCombatHide") then holdForCombat(false) end
end)

ns.Events:On("PLAYER_LOGIN", function()
  RouteLine.frame = RouteLine.frame or build()
  if not RouteLine.view then RouteLine.frame:Hide() end
end)

ns.RouteLine = RouteLine
ns.Boot:Step("Display\\RouteLine.lua")
