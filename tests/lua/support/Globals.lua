local _, ns = ...
-- outside-limit: selene refuses to assign a global that has args; tests/test-globals.test.mjs checks the names
-- selene: allow(global_usage)
ns.TestGlobals = _G
