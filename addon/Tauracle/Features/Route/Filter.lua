-- RestedXP's `<<` filter, ported as a pure function (RXPGuides GuideLoader.lua `applies`).
-- "/" separates alternatives; words in one alternative must all match; "!" negates a word or a "(...)" group.
-- A word matches the class, race (Undead is the game's Scourge), faction, a minimum level number, the game
-- (FOREVER), the gender (Male/Female) or the locale. ctx = { class, race, faction, level, game, gender, locale }.
local _, ns = ...

local function word(entry, ctx)
  local upper = string.upper(entry)
  if entry == "Undead" then entry = "Scourge" end
  local level = tonumber(entry)
  if level then return (ctx.level or 1) >= level end
  return upper == ctx.class or entry == ctx.race or entry == ctx.faction or upper == ctx.game
    or (ctx.gender ~= nil and upper == ctx.gender) or (ctx.locale ~= nil and entry == ctx.locale)
end

local parse

local function group(op, inner, ctx)
  if parse(inner, ctx) ~= (op == "!") then return "__TRUE" end
  return "__FALSE"
end

function parse(text, ctx)
  text = string.gsub(text, "(!?)%(%s*(.-)%s*%)", function(op, inner) return group(op, inner, ctx) end)
  for alternative in string.gmatch(text, "[^/]+") do
    local ok = true
    for entry in string.gmatch(alternative, "!?[%w_]+") do
      local negate = string.sub(entry, 1, 1) == "!"
      if negate then entry = string.sub(entry, 2) end
      local hit
      if entry == "__TRUE" then hit = true elseif entry == "__FALSE" then hit = false else hit = word(entry, ctx) end
      if hit == negate then ok = false break end
    end
    if ok then return true end
  end
  return false
end

ns.RouteFilter = {
  Applies = function(text, ctx)
    if text == nil or string.find(text, "%S") == nil then return true end
    return parse(text, ctx)
  end,
}
ns.Boot:Step("Features\\Route\\Filter.lua")
