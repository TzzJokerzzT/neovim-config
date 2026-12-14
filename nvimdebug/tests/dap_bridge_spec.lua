local h = require("tests.helpers")
local bridge = require("nvimdebug.dap_bridge")
local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

config.setup({ auto_open = false, persistence = { enabled = false } })
state.reset_all()

-- Mock nvim-dap object
local listeners = { before = {}, after = {} }
for _, phase in ipairs({ "before", "after" }) do
  for _, ev in ipairs({
    "event_initialized",
    "event_stopped",
    "event_continued",
    "event_terminated",
    "event_exited",
    "event_output",
    "event_breakpoint",
  }) do
    listeners[phase][ev] = {}
  end
end

local last_exception_filters = nil
local mock_dap = {
  listeners = listeners,
  set_exception_breakpoints = function(f)
    last_exception_filters = f
  end,
  run = function() end,
  continue = function() end,
}

local function make_session(id, name)
  return {
    id = id,
    config = { name = name },
    capabilities = {
      exceptionBreakpointFilters = {
        { filter = "uncaught", label = "Uncaught", default = true },
        { filter = "all", label = "All", default = false },
      },
    },
    close = function() end,
    request = function(_, cmd, args, cb)
      if cmd == "threads" then
        cb(nil, { threads = { { id = 1, name = "Main" } } })
      elseif cmd == "stackTrace" then
        cb(nil, {
          stackFrames = {
            { id = 10, name = "main", line = 8, source = { path = "/tmp/demo.ts", name = "demo.ts" } },
          },
        })
      elseif cmd == "scopes" then
        cb(nil, { scopes = { { name = "Locals", variablesReference = 50 } } })
      elseif cmd == "variables" then
        cb(nil, {
          variables = {
            { name = "total", value = "42", type = "number", variablesReference = 0 },
          },
        })
      elseif cmd == "evaluate" then
        cb(nil, { result = "84", type = "number", variablesReference = 0 })
      elseif cmd == "setExceptionBreakpoints" then
        last_exception_filters = args.filters
        cb(nil, {})
      else
        cb(nil, {})
      end
    end,
  }
end

bridge.set_dap_module(mock_dap)
h.ok(bridge.attach_listeners(), "attaches listeners to mock dap")

h.section("initialized, stopped, watches, and output events")
local s1 = make_session(1, "Backend")
state.add_watch("total * 2")

listeners.after.event_initialized.nvimdebug(s1)
listeners.after.event_stopped.nvimdebug(s1, { threadId = 1 })

vim.wait(300, function()
  local sess = state.active_session()
  return sess ~= nil and sess.vars_by_ref[50] ~= nil and state.get().watches[1].value == "84"
end, 10)

local sess = state.active_session()
h.ok(sess ~= nil and sess.status == "paused", "session marked paused on event_stopped")
h.eq(sess.vars_by_ref[50][1].value, "42", "fetches scope variables")
h.eq(state.get().watches[1].value, "84", "re-evaluates watch expressions on stop")
h.eq(state.get().stopped_location.line, 8, "tracks stopped line")

listeners.after.event_output.nvimdebug(s1, { category = "stderr", output = "Boom at /tmp/demo.ts:15\n" })
h.eq(#state.get().output_entries, 1, "records output entry")
h.eq(state.get().output_entries[1].line, 15, "parses file:line from output")

h.section("disabled breakpoint preservation & exception filters")
bridge.toggle_breakpoint("/tmp/demo.ts", 20)
bridge.toggle_breakpoint_enabled("/tmp/demo.ts", 20)
local bp = state.find_breakpoint("/tmp/demo.ts", 20)
h.ok(bp ~= nil and bp.enabled == false, "disabled breakpoint remains in store")

bridge.toggle_exception_filter("all")
h.ok(vim.tbl_contains(last_exception_filters, "all"), "pushes updated exception filters to session")

h.section("compound stopAll termination")
local s2 = make_session(2, "Frontend")
listeners.after.event_initialized.nvimdebug(s2)
state.ensure_session(1, { compound_group = "cg1" })
state.ensure_session(2, { compound_group = "cg1" })
listeners.after.event_terminated.nvimdebug(s1)
h.eq(#state.get().session_order, 0, "terminating one compound member stops all siblings in group")

h.finish()
