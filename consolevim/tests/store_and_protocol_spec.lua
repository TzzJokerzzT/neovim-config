local h = require("tests.helpers")
local config = require("consolevim.config")
local protocol = require("consolevim.protocol")
local store = require("consolevim.store")

config.setup({ max_history_per_line = 3, max_stream_entries = 10, dim_on_restart = true })
store.reset_all()
store.set_workspace("/tmp/ws")

h.section("protocol validation")
local ev, err = protocol.decode_line('{"type":"log","level":"warn","file":"/tmp/ws/a.ts","line":5,"preview":"hi","ts":100}')
h.ok(err == nil and ev ~= nil, "decodes valid log event")
h.eq(ev.level, "warn", "preserves log level")

local bad, berr = protocol.decode_line('{"type":"unknown_type"}')
h.ok(bad == nil and berr ~= nil, "rejects unknown event type cleanly")

h.section("store hit counting, delta timing, and ring buffer caps")
store.ingest({ type = "log", source = "node", level = "log", file = "/tmp/ws/a.ts", line = 10, preview = "v1", ts = 1000 })
store.ingest({ type = "log", source = "node", level = "log", file = "/tmp/ws/a.ts", line = 10, preview = "v2", ts = 1015 })
store.ingest({ type = "log", source = "node", level = "log", file = "/tmp/ws/a.ts", line = 10, preview = "v3", ts = 1030 })
store.ingest({ type = "log", source = "node", level = "log", file = "/tmp/ws/a.ts", line = 10, preview = "v4", ts = 1050 })

local lb = store.get_line("/tmp/ws/a.ts", 10)
h.ok(lb ~= nil, "creates line bucket")
h.eq(lb.count, 4, "tracks total hit count")
h.eq(#lb.entries, 3, "caps per-line history to max_history_per_line")
h.eq(lb.entries[1].preview, "v2", "evicts oldest entry from per-line ring")
h.eq(lb.last_delta_ms, 20, "computes delta_ms between consecutive invocations")

h.section("stale dimming on edit and session restart")
store.mark_file_stale("/tmp/ws/a.ts")
h.ok(store.get_line("/tmp/ws/a.ts", 10).stale == true, "marks line bucket stale on file edit")

store.ingest({ type = "log", source = "browser", level = "error", file = "/tmp/ws/b.ts", line = 3, preview = "boom", ts = 2000 })
store.ingest({ type = "session_start", session_id = "s2", source = "node", cwd = "/tmp/ws", ts = 3000 })
h.ok(store.get_line("/tmp/ws/b.ts", 3).stale == true, "dim_on_restart marks prior logs stale")

h.section("stream filtering")
local errs = store.query_stream({ level = "error" })
h.eq(#errs, 1, "filters stream by level")
local web = store.query_stream({ source = "browser", query = "boom" })
h.eq(#web, 1, "filters stream by source and query")

h.finish()
