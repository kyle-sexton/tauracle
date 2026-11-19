-- The options view model (T14): the menu as data, built only from the settings port, so a view adapter
-- (Adapters/OptionsView/AceConfig.lua, or the canvas in Display/OptionsPanel.lua) never reads saved values itself.
-- An action names the Options service method its button calls, and the argument.
local _, ns = ...

local OptionsView = {}

--- { groups = { { name, options = { { key, label, description, value, status } }, reset } }, actions }: groups in
--- menu order, each with its "Reset this group" action; the menu-wide actions in button order.
function OptionsView.Model(settings)
  local groups = {}
  for _, name in ipairs(settings:Groups()) do
    local options = {}
    for _, o in ipairs(settings:Options(name)) do
      options[#options + 1] = { key = o.key, label = o.label, description = o.description, value = settings:Get(o.key),
        status = settings:Status(o.key) }
    end
    groups[#groups + 1] = { name = name, options = options, reset = { label = "Reset this group", method = "Reset", arg = name } }
  end
  return { groups = groups, actions = {
    { label = "Rerun setup", method = "RunSetupAgain" },
    { label = "Set up combat again", method = "CombatSetupAgain" },
    { label = "Reset everything", method = "Reset", arg = "all" },
  } }
end

--- Calls the action's Options service method.
function OptionsView.Run(service, action) return service[action.method](service, action.arg) end

ns.OptionsView = OptionsView
ns.Boot:Step("Display\\Options.lua")
