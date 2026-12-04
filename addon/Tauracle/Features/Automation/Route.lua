-- Route automations (Q7, T18): what RestedXP does for the step in front of the player (RXPGuides functions.lua fly,
-- home, gossipoption, skipgossipid, skipgossip). At a flight master it flies where the guide's own `.fly` names (switch
-- routeFlight), never for a stop Tauracle inserted; at an innkeeper on a step that sets the hearth it picks the bind option and confirms it (routeHearth);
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

-- The flight the route wants now: the first `.fly` of the current part (the guide's step and the hint steps RestedXP
-- keeps active with it) not taken yet, as the taxi name (or part of it) to fly to, the element (the key it is done once
-- under) and the step. Only the guide's own `.fly` (RestedXP's): never for a stop Tauracle put ahead of the guide
-- (a training stop, class quest, turn-in or flight path) nor for a planned travel leg (owner, 2026-12-03: "this auto
-- flight path shit is annoying"). Also returns why there is none: "inserted" or "no-fly".
local function wanted()
  local route = ns.Facade.Route
  local window, ctx, _, current
  if route then window, ctx, _, current = route:Window() end
  if not window then return nil, nil, nil, "no-route" end
  if current.inserted then return nil, nil, current.value, "inserted" end
  for _, item in ipairs(window) do
    if item.part == 1 then
      for _, element in ipairs(item.step.elements) do
        if element.kind == "fly" and not performed[element] and ns.RouteFilter.Applies(element.filter, ctx) then
          return element.location, element, item.step
        end
      end
    end
  end
  return nil, nil, current.value, "no-fly"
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

-- Flights:Read (Features/Travel/Flights.lua, loaded first) has read this map's paths before this runs. Each opening
-- of the flight map with the switch on journals `route-fly`: the node flown to and the step's `.fly` that asked for it,
-- or why no flight was taken ("inserted", "no-fly", "no-node"); a flight taken is named on the step frame until landing.
ns.Events:On("TAXIMAP_OPENED", function()
  if not Automation:On("fly") then return end
  local location, element, step, why = wanted()
  if not element then
    if why ~= "no-route" then ns.Journal:Append("route-fly", "none", { why = why, step = step and step.id }) end
    return
  end
  local want = string.upper(location or "")
  for _, node in ipairs(want ~= "" and api.TaxiNodes() or {}) do
    local reachable = node.kind ~= "CURRENT" and node.kind ~= "NONE" and node.kind ~= "DISTANT"
    if reachable and node.name and string.find(string.upper(node.name), want, 1, true) then
      -- The flight timer (Features/Travel/Flights.lua) learns where this flight goes, as a hover tells it for the player's click.
      if ns.Flights then ns.Flights:Expect(node.index) end
      if api.FlyToNode(node.index) then
        performed[element] = true
        Automation:Done("fly", node.name)
        ns.Journal:Append("route-fly", node.name, { why = "guide", step = step.id, location = location })
        if ns.Facade.Route then
          ns.Facade.Route:FlightNote("Flying to " .. node.name .. ": the guide's step says to fly there (hold Ctrl at the flight master to skip)", true)
        end
        return
      end
    end
  end
  ns.Journal:Append("route-fly", "none", { why = "no-node", step = step.id, location = location })
  if ns.Facade.Route then
    ns.Facade.Route:FlightNote("No flight taken: no path you know from this flight master goes to " .. location)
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
