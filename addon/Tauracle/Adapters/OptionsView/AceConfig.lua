local _, ns = ...

local api = ns.ClientApi

local APP = "Tauracle"

local AceConfigView = {}

local function build(service, redraw)
  local model = service:Model()
  local function execute(action, order)
    return { type = "execute", name = action.label, order = order, func = function()
      ns.OptionsView.Run(service, action)
      redraw()
    end }
  end
  local target, values, sorting = model.target, {}, {}
  for i, choice in ipairs(target.choices) do values[choice.value], sorting[i] = choice.label, choice.value end
  local args = { target = { type = "select", style = "radio", name = target.label, order = 0, values = values, sorting = sorting,
    get = function() return target.value end,
    set = function(_, value)
      service[target.method](service, value)
      redraw()
    end } }
  for i, action in ipairs(model.actions) do args["action" .. i] = execute(action, i) end
  args.credit = { type = "description", name = model.credit, fontSize = "small", width = "full", order = 1000 }
  for i, group in ipairs(model.groups) do
    local groupArgs = { reset = execute(group.reset, 1000) }
    for j, o in ipairs(group.options) do
      local name = o.note and (o.label .. " " .. o.note) or o.label
      if o.kind == "set" then
        groupArgs[o.key] = { type = "multiselect", name = name, desc = o.description, descStyle = "hidden", width = "full",
          order = j * 4, values = o.choices or {}, get = function(_, key) return o.value[key] == true end,
          set = function(_, key, on)
            local copy = {}
            for k, v in pairs(o.value) do copy[k] = v end
            copy[key] = on and true or nil
            service:Set(o.key, copy)
            redraw()
          end }
      elseif o.kind == "choice" then
        local values, sorting = {}, {}
        for k, c in ipairs(o.choices or {}) do values[c.value], sorting[k] = c.label, c.value end
        groupArgs[o.key] = { type = "select", style = "radio", name = name, desc = o.description, descStyle = "hidden", width = "full",
          order = j * 4, values = values, sorting = sorting, get = function() return o.value end,
          set = function(_, value)
            service:Set(o.key, value)
            redraw()
          end }
      else
        groupArgs[o.key] = { type = "toggle", name = name, desc = o.description, descStyle = "hidden", width = "full", order = j * 4,
          get = function() return o.value end,
          set = function(_, value)
            service:Set(o.key, value)
            redraw()
          end }
      end
      groupArgs[o.key .. "Description"] = { type = "description", name = o.description, width = "full", order = j * 4 + 1 }
      if o.status then groupArgs[o.key .. "Status"] = { type = "description", name = o.status, order = j * 4 + 2 } end
      if o.useAccount then groupArgs[o.key .. "UseAccount"] = execute(o.useAccount, j * 4 + 3) end
    end
    args["group" .. i] = { type = "group", name = group.name, order = 10 + i, args = groupArgs }
  end
  return { type = "group", name = APP, args = args }
end

local function quietTreeTooltips(dialog)
  local tooltip = dialog.tooltip
  if not tooltip or AceConfigView.quieted == tooltip then return end
  AceConfigView.quieted = tooltip
  tooltip:HookScript("OnShow", function(tip)
    local owner = tip:GetOwner()
    local tree = type(owner) == "table" and owner.obj
    if type(tree) == "table" and tree.type == "TreeGroup" and tree:GetUserData("appName") == APP then tip:Hide() end
  end)
end

function AceConfigView:Register(service)
  local config, dialog, registry = api.Library("AceConfig-3.0"), api.Library("AceConfigDialog-3.0"), api.Library("AceConfigRegistry-3.0")
  if not (config and dialog and registry) then return false end
  quietTreeTooltips(dialog)
  local function redraw() registry:NotifyChange(APP) end
  config:RegisterOptionsTable(APP, function() return build(service, redraw) end)
  local frame, categoryId = dialog:AddToBlizOptions(APP, APP)
  api.UseOptionsCategory(categoryId)
  frame:HookScript("OnHide", function() service:ResetTarget() end)
  for _, o in ipairs(ns.Settings:Options()) do ns.Settings:OnChange(o.key, redraw) end
  return true
end

ns.OptionsViews = ns.OptionsViews or {}
ns.OptionsViews.AceConfig = AceConfigView
ns.Boot:Step("Adapters\\OptionsView\\AceConfig.lua")
