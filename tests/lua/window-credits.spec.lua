-- loads: addon/Tauracle/Core/Boot.lua
-- loads: addon/Tauracle/Features/Window/Models.lua

local M = __addon_ns.WindowModels

local function about(sections)
  for _, s in ipairs(sections) do
    if s.title == "About Tauracle and credits" then return s end
  end
end

local function has(lines, needle)
  for _, line in ipairs(lines) do
    if string.find(line, needle, 1, true) then return true end
  end
  return false
end

-- Each credit the licences and the owner's credits decision ask for: who, and the licence or the visible link.
local CREDITS = {
  { "Tauracle", "GPL-3.0" },
  { "QuestieDB", "Questie team" }, { "QuestieDB", "GPL-3.0" },
  { "ForeverDB", "https://foreverdb.net" },
  { "RestedXP", "CC BY-NC-SA 4.0" },
  { "Wowhead", "Wowhead" },
  { "Next Step", "Seratur" },
  { "WhatsTraining", "MIT" }, { "GatherLite", "MIT" },
}

describe("About and credits, on the Tools tab", function()
  local section = about(M.Tools(nil, {}))

  it("is the Tools tab's last section", function()
    local sections = M.Tools(nil, {})
    expect(sections[#sections].title).to_equal("About Tauracle and credits")
  end)

  it("says what Tauracle is and where this page is", function()
    expect(section.lines[1]).to_equal("Tauracle advises your leveling (the route, quests, gear, training and talents) and never acts for you. "
      .. "This page is the last section of the Tools tab in the Tauracle window, opened from its minimap button or /taur.")
  end)

  for _, c in ipairs(CREDITS) do
    it("credits " .. c[1] .. " with " .. c[2] .. " on the same line", function()
      local found = false
      for _, line in ipairs(section.lines) do
        if string.find(line, c[1], 1, true) and string.find(line, c[2], 1, true) then found = true end
      end
      expect(found).to_equal(true)
    end)
  end

  it("shows ForeverDB's link as text, with nothing to click or fetch", function()
    expect({ has(section.lines, "https://foreverdb.net"), section.actions }).to_equal({ true, nil })
  end)
end)
