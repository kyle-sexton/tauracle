local _, ns = ...

local TrainerSource = {}

function TrainerSource:Curated(classFile) return (ns.RXPTrainerSpells or {})[classFile] end

ns.SourceAdapters = ns.SourceAdapters or {}
ns.SourceAdapters.RestedXPTrainer = {
  id = "RestedXPTrainer",
  trust = "verified",
  provides = { TrainerSource = TrainerSource },
  probe = function()
    local count = 0
    for _ in pairs(ns.RXPTrainerSpells or {}) do
      count = count + 1
    end
    if count == 0 then return false, "no RestedXP trainer list vendored" end
    return true, "classes=" .. count
  end,
}
ns.Boot:Step("Sources\\RestedXP\\Trainer.lua")
