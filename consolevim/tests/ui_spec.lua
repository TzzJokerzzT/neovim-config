local h = require("tests.helpers")
local store = require("consolevim.store")
local vtext = require("consolevim.ui.virtual_text")
local inspector = require("consolevim.ui.inspector")
local viewer = require("consolevim.ui.viewer")

store.reset_all()
local ws = h.tmpdir()
local f = ws .. "/demo.ts"
h.write(f, {
  "const user = { id: 1, name: 'Ada' };",
  "console.log(user);",
})
store.set_workspace(ws)

h.section("EOL virtual text chunks and buffer extmarks")
store.ingest({
  type = "log",
  source = "node",
  level = "log",
  file = f,
  line = 2,
  preview = "{ id: 1, name: \"Ada\" }",
  args = {
    {
      type = "object",
      preview = "{ id: 1, name: \"Ada\" }",
      children = {
        { key = "id", value = { type = "number", preview = "1" } },
        { key = "name", value = { type = "string", preview = '"Ada"' } },
      },
    },
  },
  ts = 1000,
})
store.ingest({
  type = "log",
  source = "node",
  level = "log",
  file = f,
  line = 2,
  preview = "{ id: 1, name: \"Ada\" }",
  args = {
    {
      type = "object",
      preview = "{ id: 1, name: \"Ada\" }",
      children = {
        { key = "id", value = { type = "number", preview = "1" } },
        { key = "name", value = { type = "string", preview = '"Ada"' } },
      },
    },
  },
  ts = 1025,
})

local bufnr = vim.fn.bufadd(f)
vim.fn.bufload(bufnr)
vtext.render_buffer(bufnr)
local marks = vim.api.nvim_buf_get_extmarks(bufnr, vtext.namespace(), 0, -1, { details = true })
h.eq(#marks, 1, "places one EOL extmark on line 2")
local rendered_chunks = {}
for _, ch in ipairs(marks[1][4].virt_text) do
  table.insert(rendered_chunks, ch[1])
end
local virt_str = table.concat(rendered_chunks, "")
h.ok(virt_str:find("×2") ~= nil, "includes hit count badge ×2")
h.ok(virt_str:find("%+25ms") ~= nil, "includes delta timing badge +25ms")
h.ok(virt_str:find("%[node%]") ~= nil, "includes source badge [node]")

store.mark_file_stale(f)
vtext.render_buffer(bufnr)
local stale_marks = vim.api.nvim_buf_get_extmarks(bufnr, vtext.namespace(), 0, -1, { details = true })
h.eq(stale_marks[1][4].virt_text[1][2], "ConsoleVimStale", "dims virtual text when stale")

h.section("floating inspector tree & JSON conversion")
local lbucket = store.get_line(f, 2)
local built = inspector.build_lines(lbucket, { index = 2, show_all = false, expanded = {} }, f, 2)
local itext = table.concat(built.lines, "\n")
h.ok(itext:find("#2/2") ~= nil, "shows invocation index #2/2")
h.ok(itext:find('name: "Ada"') ~= nil, "expands serialized object properties")

local plain = inspector.node_to_plain(lbucket.entries[2].args[1])
h.eq(plain.id, 1, "converts serialized number node to Lua number")
h.eq(plain.name, "Ada", "converts serialized string node to Lua string")

h.section("chronological log viewer filtering")
store.ingest({ type = "log", source = "browser", level = "error", file = f, line = 1, preview = "TypeError", ts = 2000 })
local vbuilt = viewer.build_lines(store.query_stream({ level = "error" }), { level = "error", source = "all", query = "" })
local vtext_out = table.concat(vbuilt.lines, "\n")
h.ok(vtext_out:find("%[web%]") ~= nil and vtext_out:find("TypeError") ~= nil, "renders browser error in viewer")

h.section("multiline preview regression (real nvim_buf_set_lines)")
store.ingest({
  type = "log",
  source = "browser",
  level = "warn",
  file = f,
  line = 1,
  preview = "line1\nline2\r\nline3",
  args = {
    { type = "string", preview = '"line1\\nline2\\nline3"' },
  },
  ts = 3000,
})
local ok_viewer = pcall(viewer.open)
h.ok(ok_viewer, "viewer.open renders multiline preview without nvim_buf_set_lines newline error")
viewer.close()

vim.api.nvim_set_current_buf(bufnr)
vim.api.nvim_win_set_cursor(0, { 1, 0 })
local ok_insp, insp_win = pcall(inspector.open, f, 1)
h.ok(ok_insp and insp_win ~= nil, "inspector.open renders multiline entry without error")
if insp_win and vim.api.nvim_win_is_valid(insp_win) then
  local wcfg = vim.api.nvim_win_get_config(insp_win)
  h.eq(wcfg.relative, "editor", "inspector float uses pinned editor relative positioning")
  h.eq(vim.api.nvim_get_current_win(), insp_win, "inspector enters the floating window")
end
inspector.close()
vtext.render_buffer(bufnr)
h.ok(true, "virtual_text renders multiline preview cleanly")

h.section("inspector.open_entry & viewer inline expansion & safe jump")
local chunk_entry = {
  id = 999,
  source = "browser",
  level = "log",
  file = ws .. "/_next/static/chunks/missing.js",
  line = 2298,
  preview = "Navigation rendered Array(5)",
  args = {
    { type = "string", preview = '"Navigation rendered"' },
    {
      type = "array",
      preview = "Array(5)",
      children = {
        { key = "0", value = { type = "string", preview = '"Home"' } },
        { key = "1", value = { type = "string", preview = '"About"' } },
      },
    },
  },
  stack = "  at Navigation (src/components/Navigation.tsx:19:11)",
}
local ok_open_entry = pcall(inspector.open_entry, chunk_entry)
h.ok(ok_open_entry, "inspector.open_entry opens floating detail even for non-disk chunk entry")
inspector.close()

local expanded_view = viewer.build_lines({ chunk_entry }, { level = "all", source = "all", query = "" }, {
  entries = { [999] = true },
  nodes = {},
})
local expanded_text = table.concat(expanded_view.lines, "\n")
h.ok(expanded_text:find('0: "Home"') ~= nil, "viewer inline expansion renders array element details")
h.ok(expanded_text:find("Stack trace:") ~= nil, "viewer inline expansion renders stack trace")

local jumped_missing = viewer.jump_to_entry(chunk_entry)
h.ok(jumped_missing == false, "jump_to_entry refuses to open nonexistent file instead of empty buffer")

h.section("Next.js Server Component & chunk fallback matching into open buffer")
local page_path = ws .. "/src/app/page.tsx"
h.write(page_path, {
  'import { Navigation } from "./shared/components/Navigation";',
  "",
  "export default function Home() {",
  '  console.log("Home page rendered");',
  "  return <main />;",
  "}",
})
local page_buf = vim.fn.bufadd(page_path)
vim.fn.bufload(page_buf)

store.ingest({
  type = "log",
  source = "browser",
  level = "log",
  file = "_next/static/chunks/node_modules_next_dist_f3530cac._.js",
  line = 2298,
  preview = "Server Home page rendered",
  args = {
    { type = "string", preview = '"Server"' },
    { type = "string", preview = '"Home page rendered"' },
  },
  ts = 4000,
})
local page_lb = store.get_line(page_path, 4)
h.ok(page_lb ~= nil and page_lb.count == 1, "matches Server Component log onto open page.tsx line 4")

vtext.render_buffer(page_buf)
local page_marks = vim.api.nvim_buf_get_extmarks(page_buf, vtext.namespace(), 0, -1, { details = true })
h.eq(#page_marks, 1, "renders inline extmark on page.tsx line 4")
h.eq(page_marks[1][2], 3, "places extmark on 0-based row 3 (line 4)")

-- Retroactive rematch when log arrived before buffer was loaded
local nav_path = ws .. "/src/shared/components/Navigation.tsx"
h.write(nav_path, {
  "export function Navigation() {",
  '  console.log("Navigation component rendered, isOpen:", false);',
  "  return null;",
  "}",
})
store.ingest({
  type = "log",
  source = "browser",
  level = "log",
  file = "_next/static/chunks/node_modules_next_dist_f3530cac._.js",
  line = 2298,
  preview = "Navigation component rendered, isOpen: false",
  args = {
    { type = "string", preview = '"Navigation component rendered, isOpen:"' },
    { type = "boolean", preview = "false" },
  },
  ts = 5000,
})
local nav_buf = vim.fn.bufadd(nav_path)
vim.fn.bufload(nav_buf)
h.ok(store.rematch_buffer(nav_buf), "rematch_buffer binds previously arrived unmapped log to newly opened buffer")
h.ok(store.get_line(nav_path, 2) ~= nil, "creates line bucket on Navigation.tsx line 2")

h.finish()
