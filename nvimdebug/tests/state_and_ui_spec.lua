local h = require("tests.helpers")
local state = require("nvimdebug.state")
local sidebar = require("nvimdebug.ui.sidebar")
local drawer = require("nvimdebug.ui.drawer")
local toolbar = require("nvimdebug.ui.toolbar")
local hover = require("nvimdebug.ui.hover")
local inline = require("nvimdebug.ui.inline")

state.reset_all()

h.section("sidebar accordion and variable rendering")
local sess = state.ensure_session("1", { name = "API", status = "paused" })
sess.scopes = { { name = "Locals", variablesReference = 100 } }
sess.prev_vars_by_ref = { [100] = { count = "1" } }
sess.vars_by_ref = {
  [100] = {
    { name = "count", value = "2", type = "number", variablesReference = 0 },
    { name = "user", value = "{...}", type = "Object", variablesReference = 200 },
  },
  [200] = {
    { name = "role", value = '"admin"', type = "string", variablesReference = 0 },
  },
}
sess.frames = {
  { id = 1, name = "handleRequest", line = 42, source = { path = "/tmp/app.ts", name = "app.ts" } },
}
sess.current_frame_id = 1
state.add_watch("count * 2")
state.upsert_breakpoint("/tmp/app.ts", 42, { enabled = true, condition = "count > 0" })

local built = sidebar.build_lines(state.get())
local joined = table.concat(built.lines, "\n")
h.ok(joined:find("VARIABLES") ~= nil, "renders VARIABLES section")
h.ok(joined:find("count = 2") ~= nil, "renders local variable")
h.ok(joined:find("handleRequest") ~= nil, "renders call stack frame")
h.ok(joined:find("%[if: count > 0%]") ~= nil, "renders conditional breakpoint badge")

local found_changed_hl = false
for _, hl in ipairs(built.highlights) do
  if hl.group == "NvimDebugVarChanged" then
    found_changed_hl = true
    break
  end
end
h.ok(found_changed_hl, "highlights changed variable")

state.toggle_var_expanded("1", 200)
local expanded_text = table.concat(sidebar.build_lines(state.get()).lines, "\n")
h.ok(expanded_text:find('role = "admin"') ~= nil, "renders expanded child variable")

state.toggle_section("watch")
local collapsed_text = table.concat(sidebar.build_lines(state.get()).lines, "\n")
h.ok(collapsed_text:find("count %* 2") == nil, "hides watch entries when accordion section collapsed")

h.section("drawer console & output tabs")
state.append_console({ kind = "input", text = "user" })
state.append_console({ kind = "result", text = "{...}", variables_ref = 200, expanded = true })
local con_text = table.concat(drawer.build_lines(state.get()).lines, "\n")
h.ok(con_text:find("> user") ~= nil and con_text:find('role: "admin"') ~= nil, "renders console input & expanded tree")

state.append_output({ category = "stdout", text = "listening on 3000" })
state.get().active_drawer_tab = "output"
local out_text = table.concat(drawer.build_lines(state.get()).lines, "\n")
h.ok(out_text:find("%[stdout%] listening on 3000") ~= nil, "renders output tab entries")

h.section("toolbar layout and hit testing")
local layout = toolbar.build_layout(state.get())
h.ok(layout.text:find("Continue") ~= nil and layout.text:find("Paused") ~= nil, "renders paused toolbar")
local over_btn = nil
for _, b in ipairs(layout.buttons) do
  if b.action == "step_over" then
    over_btn = b
    break
  end
end
h.ok(over_btn ~= nil, "has step_over button")
h.eq(toolbar.hit_test(over_btn.start_col, layout.buttons), "step_over", "hit_test resolves button column")

h.section("hover tree and inline values")
local hlines = hover.build_lines({
  expr = "user",
  value = "{...}",
  variables_ref = 200,
  expanded = true,
  session_id = "1",
}, state.get())
h.ok(table.concat(hlines.lines, "\n"):find('role = "admin"') ~= nil, "hover expands child properties")

local vmap = inline.collect_scope_vars(sess)
local ann = inline.compute_line_annotations({
  "function handleRequest(user) {",
  "  const next = count + 1;",
  "}",
}, vmap, 2)
h.ok(ann[1] ~= nil, "computes inline virtual text on line with count")

h.section("multiline values regression (real drawer.open & sidebar.open)")
sess.vars_by_ref[100][#sess.vars_by_ref[100] + 1] = {
  name = "multilineVar",
  value = "a\nb",
  type = "string",
  variablesReference = 0,
}
state.append_console({ kind = "error", text = "err line 1\nerr line 2" })
state.append_output({ category = "stderr", text = "out line 1\r\nout line 2" })
local ok_sidebar = pcall(sidebar.open)
local ok_drawer = pcall(drawer.open, "console")
h.ok(ok_sidebar, "sidebar.open renders multiline variable without newline error")
h.ok(ok_drawer, "drawer.open renders multiline console without newline error")
local dwin = drawer.open("console")
local dbuf = vim.api.nvim_win_get_buf(dwin)
local dlines = vim.api.nvim_buf_get_lines(dbuf, 0, -1, false)
h.ok(table.concat(dlines, "\n"):find("err line 2") ~= nil, "drawer splits multiline console entry across buffer lines")
drawer.open("output")
local olines = vim.api.nvim_buf_get_lines(dbuf, 0, -1, false)
h.ok(table.concat(olines, "\n"):find("out line 2") ~= nil, "drawer splits multiline output entry across buffer lines")
drawer.close()
sidebar.close()

h.finish()
