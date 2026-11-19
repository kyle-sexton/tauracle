-- Renders the options view model (Display/Options.lua) as an AceConfig-3.0 dialog in the game's AddOns settings.
-- The options table is a function, so AceConfig rebuilds it from a fresh model each time it draws; a settings
-- change asks it to redraw.
local _, ns = ...

local api = ns.ClientApi

local APP = "Tauracle"

local AceConfigView = {}

local function execute(service, action, order)
  return { type = "execute", name = action.label, order = order, func = function() ns.OptionsView.Run(service, action) end }
end

local function build(service)
  local model = service:Model()
  local args = {}
  for i, action in ipairs(model.actions) do args["action" .. i] = execute(service, action, i) end
  for i, group in ipairs(model.groups) do
    local groupArgs = { reset = execute(service, group.reset, 1000) }
    for j, o in ipairs(group.options) do
      groupArgs[o.key] = { type = "toggle", name = o.label, desc = o.description, descStyle = "inline", width = "full",
        order = j * 2, get = function() return o.value end, set = function(_, value) service:Set(o.key, value) end }
      if o.status then groupArgs[o.key .. "Status"] = { type = "description", name = o.status, order = j * 2 + 1 } end
    end
    args["group" .. i] = { type = "group", name = group.name, order = 10 + i, args = groupArgs }
  end
  return { type = "group", name = APP, args = args }
end

--- Registers the dialog under the game's AddOns settings; false when AceConfig-3.0 did not load.
function AceConfigView:Register(service)
  local config, dialog, registry = api.Library("AceConfig-3.0"), api.Library("AceConfigDialog-3.0"), api.Library("AceConfigRegistry-3.0")
  if not (config and dialog and registry) then return false end
  config:RegisterOptionsTable(APP, function() return build(service) end)
  local _, categoryId = dialog:AddToBlizOptions(APP, APP)
  api.UseOptionsCategory(categoryId)
  for _, o in ipairs(ns.Settings:Options()) do
    ns.Settings:OnChange(o.key, function() registry:NotifyChange(APP) end)
  end
  return true
end

ns.OptionsViews = ns.OptionsViews or {}
ns.OptionsViews.AceConfig = AceConfigView
ns.Boot:Step("Adapters\\OptionsView\\AceConfig.lua")
