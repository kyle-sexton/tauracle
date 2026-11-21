-- The spellbook's side of the Training slice: which learned spells no action bar holds, and which page Tauracle adds
-- to the game's spellbook (Display/SpellbookTraining.lua draws both).
local _, ns = ...

local api = ns.ClientApi

local Spellbook = {}
local SLOTS = 120

--- The active spells of `book` ({ { id, name, passive? } }, as ClientApi.BookSpells reads it) that no slot of the
--- 120 holds, in book order, each name once: { { id, name } }. A slot places a spell by name, so a lower rank on a
--- bar places the rank the book shows; `covered` ({ [name] = true }, CombatSetup.Covered) holds the spells a TAUR
--- macro casts, which count as placed. Another macro places nothing: its text is the player's own.
function Spellbook.Unplaced(book, actionAt, covered)
  local placed = {}
  for name in pairs(covered or {}) do placed[name] = true end
  for slot = 1, SLOTS do
    local a = actionAt(slot)
    if a and a.kind == "spell" and a.name then placed[a.name] = true end
  end
  local out = {}
  for _, s in ipairs(book) do
    if not s.passive and s.name and not placed[s.name] then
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

--- The player's spells not on a bar now.
function Spellbook.Read()
  local covered = {}
  local setup = ns.Facade.CombatSetup
  if setup and ns.Plan then covered = (setup.Covered(ns.Plan:Get().macros, api.SpellName)) end
  return Spellbook.Unplaced(api.BookSpells(), api.ActionAt, covered)
end

ns.TrainingSpellbook = Spellbook
ns.Boot:Step("Features\\Training\\Spellbook.lua")
