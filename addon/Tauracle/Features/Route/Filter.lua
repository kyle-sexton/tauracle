-- Whether a route line's `<<` filter fits the character.
-- "/" separates alternatives, any one of which may hold; every term inside one alternative must hold. A term is a
-- word or a "(...)" group, and a "!" written straight before it inverts it. Other punctuation only separates words.
-- A word holds when it names the character's class, game or gender (any case), race (Undead for the game's
-- Scourge), faction or locale (as written), or is a level the character has reached.
-- ctx = { class, race, faction, level, game, gender, locale }.
local _, ns = ...

local function names(word, ctx)
  local level = tonumber(word)
  if level then return (ctx.level or 1) >= level end
  local upper = string.upper(word)
  if upper == ctx.class or upper == ctx.game or upper == ctx.gender then return true end
  if word == "Undead" then word = "Scourge" end
  return word == ctx.race or word == ctx.faction or word == ctx.locale
end

-- Tokens are words and the marks ( ) / !. A "!" not followed by a word or "(" and a ")" closing nothing are dropped.
local function tokenize(text)
  local tokens, i, n, depth = {}, 1, string.len(text), 0
  while i <= n do
    local c = string.sub(text, i, i)
    local _, last = string.find(text, "^[%w_]+", i)
    if last then
      tokens[#tokens + 1] = string.sub(text, i, last)
      i = last
    elseif c == "!" then
      if string.find(text, "^[%w_(]", i + 1) then tokens[#tokens + 1] = c end
    elseif c == "(" then
      depth = depth + 1
      tokens[#tokens + 1] = c
    elseif c == ")" then
      if depth > 0 then depth = depth - 1; tokens[#tokens + 1] = c end
    elseif c == "/" then
      tokens[#tokens + 1] = c
    end
    i = i + 1
  end
  return tokens
end

local anyOf

-- One alternative: reads terms up to "/", ")" or the end. An alternative with no terms never holds.
local function allOf(tokens, pos, ctx)
  local holds, terms = true, 0
  while true do
    local token = tokens[pos]
    if token == nil or token == "/" or token == ")" then return holds and terms > 0, pos end
    local negate = token == "!"
    if negate then pos = pos + 1; token = tokens[pos] end
    local hit
    if token == "(" then
      hit, pos = anyOf(tokens, pos + 1, ctx)
      if tokens[pos] == ")" then pos = pos + 1 end
    else
      hit, pos = names(token, ctx), pos + 1
    end
    if hit == negate then holds = false end
    terms = terms + 1
  end
end

-- Alternatives separated by "/", up to ")" or the end.
function anyOf(tokens, pos, ctx)
  local any = false
  while true do
    local holds
    holds, pos = allOf(tokens, pos, ctx)
    any = any or holds
    if tokens[pos] ~= "/" then return any, pos end
    pos = pos + 1
  end
end

ns.RouteFilter = {
  Applies = function(text, ctx)
    if text == nil or string.find(text, "%S") == nil then return true end
    return (anyOf(tokenize(text), 1, ctx))
  end,
}
ns.Boot:Step("Features\\Route\\Filter.lua")
