local _, ns = ...

function ns.JournalRows(kind)
  local out = {}
  for _, e in ipairs(TauracleJournal.entries) do
    if e.kind == kind then out[#out + 1] = { subject = e.subject, data = e.data } end
  end
  return out
end
