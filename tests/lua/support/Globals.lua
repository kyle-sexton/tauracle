local _, ns = ...
-- outside-limit: the specs name these globals in lists and in files they load at run time
-- selene: allow(global_usage)
ns.TestGlobals = _G
