local h = require("tests.helpers")
local config = require("nvimdebug.config")
local persistence = require("nvimdebug.persistence")
local state = require("nvimdebug.state")

local pdir = h.tmpdir()
local ws = h.tmpdir()
config.setup({ persistence = { enabled = true, dir = pdir } })
state.reset_all()

h.section("atomic save and load")
state.upsert_breakpoint(ws .. "/app.ts", 12, { enabled = true, condition = "x > 5" })
state.upsert_breakpoint(ws .. "/app.ts", 24, { enabled = false, log_message = "hit {x}" })
state.add_watch("user.name")
state.toggle_exception_filter("uncaught")

local ok, err = persistence.save(ws, state.get())
h.ok(ok and err == nil, "persistence.save succeeds atomically")

local leftover = vim.fn.glob(pdir .. "/*.tmp.*", false, true)
h.eq(#leftover, 0, "no leftover temporary files after atomic rename")

state.reset_all()
local applied = persistence.apply(ws, state, nil)
h.ok(applied, "persistence.apply restores state")
local bp1 = state.find_breakpoint(ws .. "/app.ts", 12)
local bp2 = state.find_breakpoint(ws .. "/app.ts", 24)
h.ok(bp1 ~= nil and bp1.enabled == true and bp1.condition == "x > 5", "restores enabled conditional bp")
h.ok(bp2 ~= nil and bp2.enabled == false and bp2.log_message == "hit {x}", "restores disabled logpoint")
h.eq(#state.get().watches, 1, "restores watch count")
h.eq(state.get().watches[1].expr, "user.name", "restores watch expression")
h.ok(state.enabled_exception_filters()[1] == "uncaught", "restores enabled exception filters")

h.finish()
