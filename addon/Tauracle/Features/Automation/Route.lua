-- Route automations (Q7, T18): what RestedXP does for the step in front of the player (RXPGuides functions.lua fly,
-- home, gossipoption, skipgossipid, skipgossip). At a flight master it flies to the stop the step names (switch
-- routeFlight); at an innkeeper on a step that sets the hearth it picks the bind option and confirms it (routeHearth);
-- in a gossip it picks the option the step names (routeGossip). The steps are the route window's current part
-- (Features/Route RoutePort.Window). Each acts once per step element in a session, Ctrl skips it, and each action is
-- journalled as `auto`.
local _, ns = ...

local api = ns.ClientApi
local Automation = ns.Facade.Automation

local performed = {}
local cycle = {}

-- The current part's elements of `kind` whose filter applies, with the step and context.
local function elements(kind)
  local out = {}
  if not ns.Facade.Route then return out end
  local window, ctx = ns.Facade.Route:Window()
  if not window then return out end
  for _, item in ipairs(window) do
    if item.part == 1 then
      for _, element in ipairs(item.step.elements) do
        if element.kind == kind and ns.RouteFilter.Applies(element.filter, ctx) then out[#out + 1] = element end
      end
    end
  end
  return out
end

local function first(kind)
  for _, element in ipairs(elements(kind)) do
    if not performed[element] then return element end
  end
end

-- The flight the current step wants, as the taxi name (or part of it) to fly to, the key it is done once under, and
-- the place for a note when no node serves it. For an inserted stop (never the guide's flight behind it): its own
-- flight master (RoutePort.Priority's `fly.to`), else the route's planned flight leg (Route:Flight's `to`), else, for a
-- training stop, none, with its town for the note. For a guide step: its first `.fly` of the current part, else the
-- planned leg. Nil when the step wants no flight or it was taken.
local function wanted()
  local route = ns.Facade.Route
  local window, _, _, current = nil, nil, nil, nil
  if route then window, _, _, current = route:Window() end
  if not window then return nil end
  local step, plan = current.value, route.plan
  local planned = plan and plan.to
  local element = not current.inserted and first("fly")
  if element then return element.location, element, element.location end
  local fly = current.inserted and step.fly or {}
  local to = fly.to or planned
  local key = "fly:" .. step.id
  if performed[key] or not (to or fly.town) then return nil end
  return to, key, fly.town or to
end

local function pickKind(options, kind)
  for _, option in ipairs(options) do
    if option.kind == kind and api.PickGossipOption(option) then return option end
  end
end

-- `.skipgossip`: no choices picks a lone option of a gossip with no quests; one choice N picks option N (or the
-- first option at NPC N); with more, the first is the NPC (0 any) and the rest are picked in turn (RXPGuides).
local function skipChoice(element, npcId)
  local choices = element.choices
  if not choices then return 1 end
  if #choices == 1 then
    if choices[1] == npcId then return 1 end
    return choices[1] <= 9 and choices[1] or nil
  end
  if choices[1] ~= 0 and choices[1] ~= npcId then return nil end
  cycle[element] = (cycle[element] or 0) % (#choices - 1) + 1
  return choices[cycle[element] + 1]
end

--- One route gossip action for an open gossip: a step-named option, the flight master or innkeeper option on a
--- flight or hearth step, or a skipped chat line. Called by the quest automation when it picked no quest.
function Automation:RouteGossip()
  local options = api.GossipOptions()
  if #options == 0 then return end
  if self:On("gossipOption") then
    for _, element in ipairs(elements("gossip")) do
      for _, want in ipairs(performed[element] and {} or element.options or {}) do
        for _, option in ipairs(options) do
          if option.id == want and api.PickGossipOption(option) then
            performed[element] = true
            self:Done("gossip", want)
            return
          end
        end
      end
    end
  end
  if self:On("fly") and wanted() and pickKind(options, "taxi") then
    self:Done("taxi")
    return
  end
  if first("home") and self:On("hearth") and pickKind(options, "binder") then
    self:Done("binder")
    return
  end
  if not self:On("skipGossip") then return end
  local active, available = api.GossipQuests()
  if #active > 0 or #available > 0 then return end
  local npcId = api.TalkingNpcId("npc")
  for _, element in ipairs(elements("skipgossip")) do
    local index = skipChoice(element, npcId)
    local option = index and (element.choices or #options == 1) and options[index]
    if option and api.PickGossipOption(option) then
      self:Done("skipgossip", option.id or index)
      return
    end
  end
end

ns.Events:On("GOSSIP_CLOSED", function() cycle = {} end)

-- Flights:Read (Features/Travel/Flights.lua, loaded first) has read this map's paths before this runs, so a stop that
-- just became a flight is one here.
ns.Events:On("TAXIMAP_OPENED", function()
  if not Automation:On("fly") then return end
  local location, key, place = wanted()
  if not key then return end
  local want = string.upper(location or "")
  for _, node in ipairs(want ~= "" and api.TaxiNodes() or {}) do
    local reachable = node.kind ~= "CURRENT" and node.kind ~= "NONE" and node.kind ~= "DISTANT"
    if reachable and node.name and string.find(string.upper(node.name), want, 1, true) then
      -- The flight timer (Features/Travel/Flights.lua) learns where this flight goes, as a hover tells it for the player's click.
      if ns.Flights then ns.Flights:Expect(node.index) end
      if api.FlyToNode(node.index) then
        performed[key] = true
        Automation:Done("fly", node.name)
        return
      end
    end
  end
  if ns.Facade.Route and place then
    ns.Facade.Route:FlightNote("No flight taken: no path you know from this flight master goes to " .. place)
  end
end)

ns.Events:On("CONFIRM_BINDER", function()
  local element = first("home")
  if not element or not Automation:On("hearth") then return end
  if api.ConfirmHearth() then
    performed[element] = true
    Automation:Done("bind", element.areaId or element.text)
  end
end)

ns.Boot:Step("Features\\Automation\\Route.lua")
