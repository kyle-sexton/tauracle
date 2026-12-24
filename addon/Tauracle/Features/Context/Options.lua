local _, ns = ...

local Context = ns.Facade.Context

ns.Settings:Define({
  key = "autoMode",
  group = "Combat",
  label = "Switch macros by group",
  description = "Out of combat, reads your group (its size, a dungeon or raid, whether someone else tanks) and rewrites the "
    .. "TAUR macros for solo or group play, pet Growl and Torment included. Only macro text changes; your bars never move. "
    .. "Off, the macros switch on [group] alone.",
  default = true,
  perCharacter = true,
  recommended = { fast = true, safe = true, complete = true },
})

local function choices()
  local roles = ns.GeneratedPlan and ns.GeneratedPlan.barRoles
  return Context.Choices(roles, ns.ClientApi.PlayerClass())
end

ns.Settings:Define({
  key = "playMode",
  kind = "choice",
  group = "Combat",
  label = "Play mode",
  description = "Auto follows your group. Solo, Group, Tank or Healer holds that mode until you pick Auto again; the Mode "
    .. "line on the step frame and the Now tab cycle it too.",
  default = "auto",
  perCharacter = true,
  recommended = { fast = "auto", safe = "auto", complete = "auto" },
  choices = choices,
})

ns.Boot:Step("Features\\Context\\Options.lua")
