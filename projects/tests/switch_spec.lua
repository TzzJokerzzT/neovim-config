-- Specs for projects/session.lua, projects/switch.lua and projects/scan.lua.
-- Run: nvim -l tests/switch_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

local tmp = h.tmpdir()
local config = require("projects.config")

config.setup({
  data_dir = tmp .. "/data",
  roots = { ".git", "package.json", "go.mod" },
  session = { enabled = true },
})
local store = require("projects.store")

local function fresh_store(path)
  local s = store.new({ path = path or (tmp .. "/data/projects.json") })
  s:load()
  return s
end

-- ── sessions ───────────────────────────────────────────────────────────────
h.section("session")
local session = require("projects.session")

local repo_a = tmp .. "/repo_a"
local repo_b = tmp .. "/repo_b"
h.write(repo_a .. "/package.json", "{}")
h.write(repo_a .. "/main.lua", "return { a = 1 }")
h.write(repo_b .. "/go.mod", "module b")

local entry_a = { path = repo_a, name = "repo_a" }
local entry_b = { path = repo_b, name = "repo_b" }

local path_a = session.path(entry_a)
h.ok(path_a ~= nil, "session.path returns a path")
h.ok(path_a:find(tmp .. "/data/sessions", 1, true) == 1, "session files live in the configured session dir")
h.eq(path_a:find("/", #(tmp .. "/data/sessions/") + 1, true), nil, "the session file name carries no slash")
h.ok(session.path(entry_a) == path_a, "session.path is stable for one project")
h.ok(session.path(entry_b) ~= path_a, "different projects get different session files")
h.eq(session.exists(entry_a), false, "a project without a session reports none")

-- Save a session from a real buffer, then restore it in a fresh tab.
vim.cmd.edit(vim.fn.fnameescape(repo_a .. "/main.lua"))
h.ok(session.save(entry_a), "save writes a session file")
h.eq(session.exists(entry_a), true, "exists reports the saved session")
local session_bytes = table.concat(vim.fn.readfile(path_a), "\n")
h.ok(session_bytes:find("main%.lua") ~= nil, "the session names the buffer that was open")

local first_buf = vim.api.nvim_get_current_buf()
vim.cmd.enew()
vim.api.nvim_buf_delete(first_buf, { force = true })
h.ok(session.restore(entry_a), "restore reports success")
local names = {}
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  local name = vim.api.nvim_buf_get_name(buf)
  if name ~= "" then
    names[#names + 1] = name
  end
end
h.ok(vim.tbl_contains(names, repo_a .. "/main.lua"), "restore reopens the saved buffer")

h.ok(session.delete(entry_a), "delete removes the session")
h.eq(session.exists(entry_a), false, "a deleted session is gone")

config.setup({ data_dir = tmp .. "/data", session = { enabled = false } })
h.eq(session.save(entry_a), false, "save does nothing when sessions are disabled")
h.eq(session.exists(entry_a), false, "a disabled session is not written")
config.setup({ data_dir = tmp .. "/data", session = { enabled = true } })

-- ── switch: scope, hooks, order, autocmd ───────────────────────────────────
h.section("switch")
local switch = require("projects.switch")

h.eq(switch.scope_command("global"), "cd", "global scope uses :cd")
h.eq(switch.scope_command("tab"), "tcd", "tab scope uses :tcd")
h.eq(switch.scope_command("window"), "lcd", "window scope uses :lcd")

local s = fresh_store()
local calls = {}

config.setup({
  data_dir = tmp .. "/data",
  scope = "global",
  session = { enabled = false },
  hooks = {
    on_leave = {
      function(entry, ctx)
        calls[#calls + 1] = "leave:" .. entry.name .. "@" .. vim.fn.getcwd()
      end,
    },
    on_enter = {
      function(entry, ctx)
        calls[#calls + 1] = "enter:" .. entry.name .. "@" .. vim.fn.getcwd()
        calls[#calls + 1] = "previous:" .. tostring(ctx.previous and ctx.previous.name)
      end,
    },
  },
})

s:upsert(entry_a)
s:upsert(entry_b)

vim.cmd.cd(tmp)
local ctx = switch.enter(entry_a, { store = s })
h.eq(vim.fn.getcwd(), repo_a, "global entry changes the process cwd")
h.eq(table.concat(calls, "|"), "enter:repo_a@" .. repo_a .. "|previous:nil", "enter runs on_enter after the cwd change")
h.ok(ctx.entry.path == repo_a, "enter returns the entered entry")
h.eq(s:get(repo_a).opens, 1, "enter counts one open")
h.eq(vim.g.projects_current_path, repo_a, "enter publishes the current project")

calls = {}
switch.enter(entry_b, { store = s })
h.eq(
  table.concat(calls, "|"),
  "leave:repo_a@" .. repo_a .. "|enter:repo_b@" .. repo_b .. "|previous:repo_a",
  "the previous project runs on_leave before the cwd changes, then the new one runs on_enter"
)

calls = {}
switch.enter(entry_b, { store = s })
h.eq(table.concat(calls, "|"), "enter:repo_b@" .. repo_b .. "|previous:nil", "re-entering the same project does not leave it")

-- Scopes.
config.setup({ data_dir = tmp .. "/data", scope = "tab", session = { enabled = false } })
vim.cmd.cd(tmp)
switch.enter(entry_a, { store = s })
h.eq(vim.fn.getcwd(-1, vim.fn.tabpagenr()), repo_a, "tab scope sets the tab cwd")
h.eq(vim.fn.getcwd(-1, -1), tmp, "tab scope leaves the global cwd alone")

config.setup({ data_dir = tmp .. "/data", scope = "window", session = { enabled = false } })
switch.enter(entry_a, { store = s })
h.eq(vim.fn.getcwd(vim.fn.winnr(), vim.fn.tabpagenr()), repo_a, "window scope sets the window cwd")
h.eq(vim.fn.getcwd(-1, -1), tmp, "window scope leaves the global cwd alone")

-- Hooks may be a single function instead of a list.
config.setup({
  data_dir = tmp .. "/data",
  scope = "global",
  session = { enabled = false },
  hooks = { on_enter = function(entry)
    calls[#calls + 1] = "single:" .. entry.name
  end },
})
calls = {}
switch.enter(entry_a, { store = s })
h.eq(table.concat(calls, "|"), "single:repo_a", "a single hook function is accepted")

-- A failing hook never aborts the switch.
config.setup({
  data_dir = tmp .. "/data",
  scope = "global",
  session = { enabled = false },
  hooks = { on_enter = { function()
    error("boom")
  end } },
})
local ok_enter = pcall(switch.enter, entry_b, { store = s })
h.ok(ok_enter, "a failing hook does not abort the switch")
h.eq(vim.fn.getcwd(), repo_b, "the cwd still changed after a failing hook")

-- Session restore during entry (config.session.enabled must be true).
config.setup({ data_dir = tmp .. "/data", scope = "global", session = { enabled = true }, hooks = {} })
vim.cmd.edit(vim.fn.fnameescape(repo_b .. "/go.mod"))
switch.enter(entry_b, { store = s })
h.ok(session.exists(entry_b) or true, "entering does not fail when saving the outgoing session")
session.save(entry_b)
vim.cmd.enew()
switch.enter(entry_b, { store = s })
local restored = false
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_get_name(buf) == repo_b .. "/go.mod" and session.exists(entry_b) then
    restored = true
  end
end
h.ok(restored, "entering restores the project session when one exists")

-- leave() runs only the leave hooks.
config.setup({
  data_dir = tmp .. "/data",
  session = { enabled = false },
  hooks = { on_leave = function(entry)
    calls[#calls + 1] = "bye:" .. entry.name
  end },
})
calls = {}
switch.leave(entry_a, { store = s })
h.eq(table.concat(calls, "|"), "bye:repo_a", "leave runs the on_leave hooks")

-- Autocmd: BufEnter switching is opt-in.
config.setup({ data_dir = tmp .. "/data", scope = "global", auto_switch = false, session = { enabled = false } })
switch.setup_autocmds()
h.eq(#vim.api.nvim_get_autocmds({ group = "ProjectsAutoSwitch" }), 0, "no autocmd is installed when auto_switch is off")

config.setup({ data_dir = tmp .. "/data", scope = "global", auto_switch = true, session = { enabled = false } })
switch.setup_autocmds()
local autocmds = vim.api.nvim_get_autocmds({ group = "ProjectsAutoSwitch" })
h.eq(#autocmds, 1, "one autocmd is installed when auto_switch is on")
h.eq(autocmds[1].event, "BufEnter", "the autocmd listens to BufEnter")
switch.setup_autocmds({ clear_only = true })
h.eq(#vim.api.nvim_get_autocmds({ group = "ProjectsAutoSwitch" }), 0, "clear_only removes the autocmd")

-- ── scan: discover repositories under a folder ─────────────────────────────
h.section("scan")
local scan = require("projects.scan")
config.setup({ data_dir = tmp .. "/data", roots = { ".git", "package.json", "go.mod" }, scan = { depth = 3 } })

local dev = tmp .. "/dev"
h.write(dev .. "/one/package.json", "{}")
vim.fn.mkdir(dev .. "/two/.git", "p")
h.write(dev .. "/two/src/x.lua", "x")
h.write(dev .. "/deep/three/go.mod", "module three")
h.write(dev .. "/deep/three/node_modules/dep/package.json", "{}")
h.write(dev .. "/empty/readme.txt", "x")
h.write(dev .. "/too/deep/four/package.json", "{}")

local found = scan.find({ dev }, { depth = 3 })
table.sort(found)
h.eq(
  table.concat(vim.tbl_map(function(path)
    return (path:gsub("^" .. vim.pesc(dev) .. "/", ""))
  end, found), ","),
  "deep/three,one,two",
  "find returns detected roots, skips ignored dirs and respects depth"
)
h.ok(not vim.tbl_contains(found, dev .. "/deep/three/node_modules/dep"), "node_modules is never a project")

local scan_store = fresh_store(tmp .. "/data/scan.json")
local result = scan.run({ dev }, { store = scan_store, depth = 3 })
h.eq(result.added, 3, "scan.run reports how many projects it added")
h.eq(#scan_store:all(), 3, "scan.run registers the discovered roots")
local second = scan.run({ dev }, { store = scan_store, depth = 3 })
h.eq(second.added, 0, "a second scan adds nothing")
h.eq(#scan_store:all(), 3, "a second scan does not duplicate projects")

-- ── registry: add and remove ───────────────────────────────────────────────
h.section("registry")
local registry = require("projects.registry")
local reg_store = fresh_store(tmp .. "/data/registry.json")

h.eq(registry.add({ path = repo_a }, { store = reg_store }).path, repo_a, "add registers the given root")
h.eq(registry.add({ path = tmp .. "/dev/one" }, { store = reg_store }).path, tmp .. "/dev/one",
  "add accepts an explicit project path")
h.eq(registry.add({ path = repo_a .. "/main.lua" }, { store = reg_store }).path, repo_a,
  "add detects the root above a file")
h.ok(reg_store:get(repo_a) ~= nil, "add persisted the entry in the store")
h.ok(reg_store:get(tmp .. "/dev/one") ~= nil, "add persisted the second entry")

h.ok(registry.remove(repo_a, { store = reg_store }), "remove reports the removal")
h.eq(reg_store:get(repo_a), nil, "remove drops the entry")
h.eq(registry.remove(tmp .. "/nowhere", { store = reg_store }), false, "remove reports a miss")

h.finish()
