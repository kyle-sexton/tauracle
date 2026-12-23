local _, ns = ...

local TestJournal = {}
ns.TestJournal = TestJournal

function TestJournal.Entries(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = e end
  end
  return out
end

function TestJournal.Last(kind)
  local all = TestJournal.Entries(kind)
  return all[#all]
end
