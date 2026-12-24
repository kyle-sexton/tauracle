local _, ns = ...
local ClientApi = ns.ClientApi
local plain = ClientApi.plain

function ClientApi.BookSpells()
  local out = {}
  local book = C_SpellBook
  if not (book and book.GetNumSpellBookSkillLines and book.GetSpellBookItemType) then return out end
  local bank = Enum.SpellBookSpellBank.Player
  local spellKind = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell or 1
  for line = 1, plain(book.GetNumSpellBookSkillLines()) or 0 do
    local info = book.GetSpellBookSkillLineInfo(line)
    if info and plain(info.shouldHide) ~= true and plain(info.offSpecID) == nil then
      local offset = plain(info.itemIndexOffset) or 0
      for slot = offset + 1, offset + (plain(info.numSpellBookItems) or 0) do
        local kind, action, spellId = book.GetSpellBookItemType(slot, bank)
        kind, action, spellId = plain(kind), plain(action), plain(spellId)
        if kind == spellKind then
          out[#out + 1] = {
            id = spellId or action,
            name = plain(book.GetSpellBookItemName(slot, bank)),
            passive = plain(book.IsSpellBookItemPassive(slot, bank)) == true,
            general = line == 1 or nil,
          }
        end
      end
    end
  end
  return out
end

local learned, learnedAt

local function learnedTop()
  local now = GetTime and plain(GetTime())
  if learned and now ~= nil and now == learnedAt then return learned end
  learned, learnedAt = {}, now
  for _, s in ipairs(ClientApi.BookSpells()) do
    if s.name and s.id then learned[s.name] = s.id end
  end
  return learned
end

function ClientApi.SpellBookUnread()
  local book = C_SpellBook
  return book ~= nil and book.GetNumSpellBookSkillLines ~= nil and next(learnedTop()) == nil
end

local TITLES = { Apprentice = 1, Journeyman = 2, Expert = 3, Artisan = 4 }

local function rankOf(spellId)
  local text = ClientApi.SpellSubtext(spellId) or ""
  return TITLES[text] or tonumber(string.match(text, "%d+"))
end

function ClientApi.HigherRank(spellId, levels)
  local name = ClientApi.SpellName(spellId)
  local top = name and learnedTop()[name]
  if not top or top == spellId then return nil end
  local mine, best = rankOf(spellId), rankOf(top)
  if not (mine and best) then
    mine, best = levels and levels[spellId], levels and levels[top]
  end
  return mine and best and best > mine and top or nil
end

function ClientApi.HasSpell(spellId) return ClientApi.KnownSpell(spellId) or ClientApi.HigherRank(spellId) ~= nil end

function ClientApi.KnowsSpell(spellId)
  if not spellId then return false end
  local name = ClientApi.SpellName(spellId)
  local top = name and learnedTop()[name]
  if top then return true, top end
  if ClientApi.KnownSpell(spellId) then return true, spellId end
  return false
end

function ClientApi.StanceSpells()
  local out = {}
  if not (GetNumShapeshiftForms and GetShapeshiftFormInfo) then return out end
  for index = 1, plain(GetNumShapeshiftForms()) or 0 do
    local _, _, _, id = GetShapeshiftFormInfo(index)
    id = plain(id)
    if id then out[#out + 1] = { id = id, name = ClientApi.SpellName(id) } end
  end
  return out
end

function ClientApi.SpellBook()
  local frame = PlayerSpellsFrame and PlayerSpellsFrame.SpellBookFrame
  if frame then return frame, frame.CategoryTabSystem ~= nil and frame.PagedSpellsFrame ~= nil end
  if SpellBookFrame then return SpellBookFrame, false end
  return nil
end

function ClientApi.OnSpellBookLoaded(fn)
  if ClientApi.SpellBook() or ClientApi.AddOnLoaded("Blizzard_PlayerSpells") then return fn() end
  local watcher = CreateFrame("Frame")
  watcher:RegisterEvent("ADDON_LOADED")
  watcher:SetScript("OnEvent", function(self, _, name)
    if ClientApi.SpellBook() or name == "Blizzard_PlayerSpells" then
      self:UnregisterAllEvents()
      fn()
    end
  end)
end

local SPELLBOOK_EVENTS = { "Show", "Hide", "DisplayedSpellsChanged" }

function ClientApi.OnSpellBookChange(book, fn, owner)
  if EventRegistry then
    for _, event in ipairs(SPELLBOOK_EVENTS) do
      EventRegistry:RegisterCallback("PlayerSpellsFrame.SpellBookFrame." .. event, fn, owner)
    end
  end
  for _, script in ipairs({ "OnShow", "OnHide", "OnSizeChanged" }) do
    book:HookScript(script, fn)
  end
  local paged = book.PagedSpellsFrame
  local controls = paged and paged.PagingControls
  if controls and controls.PrevPageButton then controls.PrevPageButton:HookScript("OnClick", fn) end
  if controls and controls.NextPageButton then controls.NextPageButton:HookScript("OnClick", fn) end
  if paged then paged:HookScript("OnMouseWheel", fn) end
end

function ClientApi.SpellBookItems(book)
  local out = {}
  local paged = book and book.PagedSpellsFrame
  if not (paged and paged.EnumerateFrames) then return out end
  ClientApi.Protect("SpellBookItems", function()
    for _, item in paged:EnumerateFrames() do
      if item.HasValidData and item:HasValidData() and item.Button and item.Name then
        out[#out + 1] = {
          button = item.Button,
          name = plain(item.Name:GetText()),
          unlearned = item.RequiredLevel ~= nil and item.RequiredLevel:IsShown() == true,
        }
      end
    end
  end)()
  return out
end

function ClientApi.SpellBookState(book)
  local tabs = book.CategoryTabSystem
  local search = book.SearchBox
  local whatsTraining = WhatsTrainingLauncher
  local beside = whatsTraining and whatsTraining:IsShown() and whatsTraining or tabs
  return { tab = tabs and tabs.selectedTabID, searching = search ~= nil and search:HasFocus() == true, beside = beside }
end

ns.Boot:Step("Core\\ClientApi\\Spellbook.lua")
