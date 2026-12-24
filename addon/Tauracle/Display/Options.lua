local _, ns = ...

local OptionsView = {}

local FOREVERDB_CREDIT = "Data from ForeverDB.net (https://foreverdb.net)"

local TARGETS =
  { { value = "account", label = "All characters" }, { value = "character", label = "This character only" } }

--- { target, groups = { { name, options = { { key, kind?, label, description, value, choices?, status, note, useAccount } }, reset } },
--- actions }: the "Change settings for" choice (`target`, "account" unless given), groups in menu order, each with
--- its "Reset this group" action, and the menu-wide actions in button order. Each value is the target's: at All
--- characters the account's (or the default), at This character only what this character sees; there an option
--- this character overrides carries the note "(this character)" and its "Use account setting" action. A switch has
--- no kind; a "set" option's value is { [key] = true } over its choices { [key] = label }; a "choice" option's is
--- one value of its choices { { value, label } }. An option with a shown() test is listed only while it holds.
function OptionsView.Model(settings, target)
  target = target or "account"
  local groups = {}
  local function entryOf(o)
    local entry = {
      key = o.key,
      kind = o.kind,
      label = o.label,
      description = o.description,
      value = settings:Value(o.key, target),
      choices = o.choices and o.choices(),
      status = settings:Status(o.key),
    }
    if target == "character" and settings:Overridden(o.key) then
      entry.note = "(this character)"
      entry.useAccount = { label = "Use account setting", method = "UseAccount", arg = o.key }
    end
    return entry
  end
  for _, name in ipairs(settings:Groups()) do
    local options = {}
    for _, o in ipairs(settings:Options(name)) do
      if not o.shown or o.shown() then options[#options + 1] = entryOf(o) end
    end
    groups[#groups + 1] =
      { name = name, options = options, reset = { label = "Reset this group", method = "Reset", arg = name } }
  end
  return {
    target = { label = "Change settings for", value = target, choices = TARGETS, method = "SetTarget" },
    groups = groups,
    actions = {
      { label = "Rerun setup", method = "RunSetupAgain" },
      { label = "Set up combat again", method = "CombatSetupAgain" },
      { label = "Reset everything", method = "Reset", arg = "all" },
    },
    credit = FOREVERDB_CREDIT,
  }
end

function OptionsView.Run(service, action) return service[action.method](service, action.arg) end

ns.OptionsView = OptionsView
ns.Boot:Step("Display\\Options.lua")
