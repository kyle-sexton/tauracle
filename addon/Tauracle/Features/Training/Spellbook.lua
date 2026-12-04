-- The spellbook's side of the Training slice: which learned spells no action bar holds, and which page Tauracle adds
-- to the game's spellbook (Display/SpellbookTraining.lua draws both).
local _, ns = ...

local api = ns.ClientApi

local Spellbook = {}
local SLOTS = 120

--- The active spells of `book` ({ { id, name, passive?, general? } }, as ClientApi.BookSpells reads it) that no slot
--- of the 120 holds, in book order, each name once: { { id, name } }. Only a spell's own button places it, by name, so
--- a lower rank on a bar places the rank the book shows. A macro places nothing, a TAUR one that casts it included:
--- every spell gets its own button. opts.stance ({ { id, name } }): the stance bar's forms and stances, placed there.
--- opts.general (name -> true): the General line's spells to list (racials, professions); the rest of it is left out.
function Spellbook.Unplaced(book, actionAt, opts)
  opts = opts or {}
  local placed, stanceId = {}, {}
  for slot = 1, SLOTS do
    local a = actionAt(slot)
    if a and a.kind == "spell" and a.name then placed[a.name] = true end
  end
  for _, f in ipairs(opts.stance or {}) do
    if f.name then placed[f.name] = true end
    if f.id then stanceId[f.id] = true end
  end
  local general = opts.general or {}
  local out = {}
  for _, s in ipairs(book) do
    if not s.passive and s.name and not placed[s.name] and not stanceId[s.id] and (not s.general or general[s.name]) then
      placed[s.name] = true
      out[#out + 1] = { id = s.id, name = s.name }
    end
  end
  return out
end

function Spellbook.NameSet(list)
  local set = {}
  for _, s in ipairs(list) do set[s.name] = true end
  return set
end

--- "tab" (a page of its own in a paged spellbook, as Forever's), "button" (one that opens the window's Training tab,
--- in any other spellbook), or "none" (switched off, or no spellbook found).
function Spellbook.Path(found)
  if not found.on or not found.book then return "none" end
  return found.paged and "tab" or "button"
end

-- The General line's spells worth a button: the racials and professions of the plan's bar roles.
local function generalNames()
  local roles = ns.GeneratedPlan and ns.GeneratedPlan.barRoles
  local shared = roles and roles.shared and roles.shared.roles or {}
  local set = {}
  for _, role in ipairs({ "shared", "profession" }) do
    for _, e in ipairs(shared[role] and shared[role].spells or {}) do set[type(e) == "table" and e.name or e] = true end
  end
  return set
end

--- The player's spells not on a bar now.
function Spellbook.Read()
  return Spellbook.Unplaced(api.BookSpells(), api.ActionAt, { stance = api.StanceSpells(), general = generalNames() })
end

ns.TrainingSpellbook = Spellbook
ns.Boot:Step("Features\\Training\\Spellbook.lua")
