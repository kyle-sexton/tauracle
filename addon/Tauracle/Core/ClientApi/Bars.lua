-- The bar layout preview's reads (Features/BarLayout): the spellbook at each spell's highest rank, the talent spec
-- groups and the mount journal. Read only.
local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

--- Each spell of the player's spellbook once, at its highest rank: { name, id }, sorted by name. Passive spells,
--- lower ranks and off-spec lines are left out, as installed EllesmereUIForeverEssentials_Uprank.lua reads the book
--- (:49-60); the General line is read too (racials, Attack, professions).
function ClientApi.SpellbookTop()
  local book, out, at = C_SpellBook, {}, {}
  if not (book and book.GetNumSpellBookSkillLines and book.GetSpellBookItemInfo) then return out end
  local bank = Enum.SpellBookSpellBank.Player
  local spellKind = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell or 1
  local lowRank = book.IsSpellBookItemLowRank
  for line = 1, plain(book.GetNumSpellBookSkillLines()) or 0 do
    local li = book.GetSpellBookSkillLineInfo(line)
    if li and plain(li.offSpecID) == nil then
      local offset = plain(li.itemIndexOffset) or 0
      for slot = offset + 1, offset + (plain(li.numSpellBookItems) or 0) do
        if
          plain(book.GetSpellBookItemType(slot, bank)) == spellKind
          and plain(book.IsSpellBookItemPassive(slot, bank)) ~= true
          and not (lowRank and plain(lowRank(slot, bank)) == true)
        then
          local info = book.GetSpellBookItemInfo(slot, bank)
          local name, id = info and plain(info.name), info and plain(info.spellID)
          if name and id then
            -- The book lists ranks lowest first: a later one of the same name is the higher rank.
            if at[name] then
              out[at[name]].id = id
            else
              out[#out + 1] = { name = name, id = id }
              at[name] = #out
            end
          end
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

--- The talent spec group in use (1 or 2) and how many the character has (2 with dual spec), as installed
--- EllesmereUIAuraBuffReminders reads them (EUI_AuraBuffReminders_Loadouts.lua:175-181); 1 and 1 without the calls.
function ClientApi.SpecGroups()
  local count, active
  if GetNumSpecGroups then
    local ok, n = pcall(GetNumSpecGroups)
    count = ok and plain(n) or nil
  end
  local f = C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup
  if f then
    local ok, g = pcall(f)
    active = ok and plain(g) or nil
  end
  return type(active) == "number" and active or 1, type(count) == "number" and count > 0 and count or 1
end

local FACTION = { [0] = "Horde", [1] = "Alliance" }

local function mountType(journal, mountId)
  if not journal.GetMountInfoExtraByID then return nil end
  return plain((select(5, journal.GetMountInfoExtraByID(mountId))))
end

function ClientApi.KnownMounts()
  local journal, out = C_MountJournal, {}
  if not (journal and journal.GetMountIDs and journal.GetMountInfoByID) then return out end
  for _, mountId in ipairs(journal.GetMountIDs() or {}) do
    local name, spellId, _, _, usable, _, _, factionOnly, faction, hidden, collected = journal.GetMountInfoByID(mountId)
    if plain(collected) and not plain(hidden) and plain(name) then
      out[#out + 1] = {
        id = plain(mountId),
        name = plain(name),
        spell = plain(spellId),
        usable = plain(usable) == true,
        faction = plain(factionOnly) and FACTION[plain(faction)] or nil,
        type = mountType(journal, mountId),
      }
    end
  end
  return out
end

ns.Boot:Step("Core\\ClientApi\\Bars.lua")
