-- Specs for projects/config.lua, projects/detect.lua and projects/store.lua.
-- Run: nvim -l tests/core_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

-- ── config: defaults, deep merge, validation ────────────────────────────────
h.section("config")
local config = require("projects.config")

h.ok(type(config.defaults.scope) == "string", "defaults.scope exists")
h.ok(type(config.defaults.roots) == "table" and #config.defaults.roots > 0, "defaults.roots is a non-empty list")
h.ok(config.defaults.roots[0] == nil, "defaults.roots is a list, not a map")
h.ok(vim.tbl_contains(config.defaults.roots, ".git"), "defaults.roots contains .git")
h.ok(vim.tbl_contains(config.defaults.roots, "package.json"), "defaults.roots contains package.json")
h.ok(vim.tbl_contains(config.defaults.roots, "go.mod"), "defaults.roots contains go.mod")
h.ok(config.defaults.auto_switch == false, "auto_switch is off by default")
h.ok(config.defaults.session.enabled == true, "sessions are on by default")
h.ok(config.defaults.picker == "ui", "default picker is vim.ui.select")

local merged = config.resolve({ scope = "tab", design = { layout = "split", width = 80 } })
h.eq(merged.scope, "tab", "resolve applies the override")
h.eq(merged.design.layout, "split", "resolve applies a nested override")
h.eq(merged.design.width, 80, "resolve keeps the nested override value")
h.ok(merged.design.height ~= nil, "resolve keeps sibling defaults of the overridden table")
h.eq(merged.session.enabled, true, "resolve keeps untouched tables")
h.eq(config.get().scope, config.defaults.scope, "get returns the active config before setup")
config.setup({ scope = "window" })
h.eq(config.get().scope, "window", "setup applies the active config")
config.setup({})
h.ok(type(config.get().data_dir) == "string" and config.get().data_dir:find("projects", 1, true) ~= nil,
  "data_dir lives under a projects directory")
h.ok(config.get().store_path:find("projects.json", 1, true) ~= nil, "store_path points at projects.json")

h.error_from(function()
  config.resolve({ scope = "everywhere" })
end, "scope")
h.error_from(function()
  config.resolve({ picker = "none" })
end, "picker")
h.error_from(function()
  config.resolve({ design = { layout = "floating" } })
end, "layout")
h.error_from(function()
  config.resolve({ session = { format = "binary" } })
end, "format")
h.error_from(function()
  config.resolve({ roots = "package.json" })
end, "roots")

-- User overrides never mutate the defaults table.
local roots_before = #config.defaults.roots
h.eq(table.concat(config.resolve({ roots = { ".hg" } }).roots, ","), ".hg", "roots override replaces the list")
h.ok(
  #config.defaults.roots == roots_before and vim.tbl_contains(config.defaults.roots, "package.json"),
  "resolve does not mutate defaults.roots"
)
config.resolve({ hooks = { on_enter = { function() end } } })
h.eq(#config.defaults.hooks.on_enter, 0, "resolve does not mutate defaults.hooks")

-- ── detect: upward root search with configurable patterns ───────────────────
h.section("detect")
local detect = require("projects.detect")
local tmp = h.tmpdir()

local repo = tmp .. "/dev/app"
h.write(repo .. "/package.json", "{}")
h.write(repo .. "/src/deep/file.lua", "return 1")
h.write(tmp .. "/dev/other/notes.txt", "x")

h.eq(detect.root(repo .. "/src/deep/file.lua"), repo, "finds the nearest marker from a file path")
h.eq(detect.root(repo .. "/src"), repo, "falls back to searching from a directory")
h.eq(detect.root(tmp .. "/dev/other/notes.txt"), nil, "returns nil without a marker")
h.eq(detect.root(repo .. "/src/deep/file.lua", { patterns = { ".git" } }), nil, "honours a custom pattern list")

-- A `.git` directory and a glob pattern both count as markers.
local repo2 = tmp .. "/dev/glob"
vim.fn.mkdir(repo2 .. "/.git", "p")
vim.fn.mkdir(repo2 .. "/deep/nested", "p")
h.eq(detect.root(repo2 .. "/deep/nested"), repo2, "a marker directory is a root")

local globrepo = tmp .. "/dev/glob2"
h.write(globrepo .. "/sub/x.csproj", "<Project/>")
h.eq(detect.root(globrepo .. "/sub", { patterns = { "*.csproj" } }), globrepo .. "/sub", "a glob marker is a root")

-- The nearest root wins over a farther one.
h.write(repo .. "/src/package.json", "{}")
h.eq(detect.root(repo .. "/src/deep"), repo .. "/src", "the nearest marker wins")
vim.fn.delete(repo .. "/src/package.json")

-- `stop` bounds the search.
h.eq(detect.root(repo .. "/src/deep", { stop = repo .. "/src" }), nil, "stop bounds the upward search")

-- ── detect.workspaces: monorepo subprojects ────────────────────────────────
h.section("workspaces")
local mono = tmp .. "/mono"
h.write(mono .. "/package.json", { '{ "name": "mono", "workspaces": ["packages/*"] }' })
h.write(mono .. "/packages/api/package.json", '{"name":"api"}')
h.write(mono .. "/packages/web/package.json", '{"name":"web"}')
h.write(mono .. "/node_modules/dep/package.json", '{"name":"dep"}')

local ws = detect.workspaces(mono)
local names = {}
for _, item in ipairs(ws) do
  names[#names + 1] = item.name
end
h.eq(table.concat(names, ","), "api,web", "package.json workspaces expand to subprojects, sorted, without node_modules")
h.eq(ws[1].path, mono .. "/packages/api", "a subproject carries its absolute path")

h.write(mono .. "/pnpm-workspace.yaml", { "packages:", "  - 'apps/*'" })
h.write(mono .. "/apps/site/package.json", '{"name":"site"}')
names = {}
for _, item in ipairs(detect.workspaces(mono)) do
  names[#names + 1] = item.name
end
h.eq(table.concat(names, ","), "api,site,web", "pnpm-workspace.yaml adds subprojects")

local gowork = tmp .. "/gowork"
h.write(gowork .. "/go.work", { "go 1.22", "", "use (", "\t./cmd/tool", "\t./lib/core", ")" })
h.write(gowork .. "/cmd/tool/go.mod", "module tool")
h.write(gowork .. "/lib/core/go.mod", "module core")
names = {}
for _, item in ipairs(detect.workspaces(gowork)) do
  names[#names + 1] = item.name
end
h.eq(table.concat(names, ","), "core,tool", "go.work `use` directives are subprojects")

local cargo = tmp .. "/cargo"
h.write(cargo .. "/Cargo.toml", { "[workspace]", 'members = ["crates/a", "crates/b"]' })
h.write(cargo .. "/crates/a/Cargo.toml", "[package]\nname = \"a\"")
h.write(cargo .. "/crates/b/Cargo.toml", "[package]\nname = \"b\"")
names = {}
for _, item in ipairs(detect.workspaces(cargo)) do
  names[#names + 1] = item.name
end
h.eq(table.concat(names, ","), "a,b", "Cargo workspace members are subprojects")
h.eq(#detect.workspaces(tmp .. "/dev/other"), 0, "a plain directory has no workspaces")

-- ── store: atomic JSON registry ────────────────────────────────────────────
h.section("store")
local store = require("projects.store")

local data = tmp .. "/data"
local path = data .. "/projects.json"
local clock = 1000
local s = store.new({ path = path, now = function()
  clock = clock + 1
  return clock
end })
s:load()
h.eq(#s:all(), 0, "a missing store loads empty")

s:upsert(tmp .. "/dev/app")
s:upsert(tmp .. "/dev/other", { name = "custom" })
h.eq(#s:all(), 2, "upsert records projects")
h.eq(s:get(tmp .. "/dev/app").name, "app", "the default name is the directory basename")
h.eq(s:get(tmp .. "/dev/other").name, "custom", "an explicit name wins")

s:touch(tmp .. "/dev/app")
h.eq(s:get(tmp .. "/dev/app").opens, 1, "touch increments the open counter")
h.ok(s:get(tmp .. "/dev/app").last_access > s:get(tmp .. "/dev/other").last_access, "touch updates last_access")
h.eq(s:all()[1].path, tmp .. "/dev/app", "entries are sorted by recency")

s:set_pinned(tmp .. "/dev/other", true)
h.eq(s:all()[1].path, tmp .. "/dev/other", "a pinned entry sorts first")
s:set_pinned(tmp .. "/dev/other", false)
h.eq(s:all()[1].path, tmp .. "/dev/app", "unpinning restores recency order")

s:add_tag(tmp .. "/dev/app", "work")
s:add_tag(tmp .. "/dev/app", "work")
s:add_tag(tmp .. "/dev/app", "personal")
h.eq(table.concat(s:get(tmp .. "/dev/app").tags, ","), "personal,work", "tags are unique and sorted")
s:remove_tag(tmp .. "/dev/app", "personal")
h.eq(table.concat(s:get(tmp .. "/dev/app").tags, ","), "work", "remove_tag drops one tag")
h.eq(#s:filter({ tag = "work" }), 1, "filter narrows by tag")
h.eq(#s:filter({ tag = "missing" }), 0, "filter returns nothing for an unknown tag")
h.eq(#s:filter({ query = "app" }), 1, "filter narrows by name substring")

s:set_note(tmp .. "/dev/app", "remember the fixture")
h.eq(s:get(tmp .. "/dev/app").notes, "remember the fixture", "notes round-trip")

s:add_todo(tmp .. "/dev/app", "ship it")
s:add_todo(tmp .. "/dev/app", "write docs")
h.eq(#s:get(tmp .. "/dev/app").todos, 2, "todos are appended")
h.eq(s:get(tmp .. "/dev/app").todos[1].done, false, "a new todo starts open")
s:toggle_todo(tmp .. "/dev/app", 1)
h.eq(s:get(tmp .. "/dev/app").todos[1].done, true, "toggle_todo flips done")
h.eq(#s:get(tmp .. "/dev/app").todos, 2, "toggle_todo keeps both todos")

s:add_file(tmp .. "/dev/app", "src/deep/file.lua")
s:add_file(tmp .. "/dev/app", "src/deep/file.lua")
h.eq(#s:get(tmp .. "/dev/app").files, 1, "pinned files are unique")
h.eq(s:get(tmp .. "/dev/app").files[1], "src/deep/file.lua", "pinned files are stored relative to the root")
s:remove_file(tmp .. "/dev/app", "src/deep/file.lua")
h.eq(#s:get(tmp .. "/dev/app").files, 0, "remove_file drops a file")

s:save()
h.ok(vim.fn.filereadable(path) == 1, "save writes the store file")
local decoded = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
h.ok(type(decoded.projects) == "table", "the file has a projects map")
h.ok(decoded.version ~= nil, "the file carries a schema version")
local leftovers = vim.fn.glob(data .. "/*", false, true)
h.eq(#leftovers, 1, "save leaves no temporary file behind (atomic rename)")

-- A corrupt store degrades to empty instead of erroring.
local corrupt = data .. "/corrupt.json"
h.write(corrupt, "{ this is not json")
local c = store.new({ path = corrupt })
c:load()
h.eq(#c:all(), 0, "a corrupt store loads empty")
h.ok(type(c.load_error) == "string", "a corrupt store reports load_error")

-- A failed write keeps the previous file intact (an unwritable directory).
local guarded_dir = data .. "/guarded"
local s2 = store.new({ path = guarded_dir .. "/projects.json", now = function()
  return clock
end })
s2:load()
s2:upsert(tmp .. "/dev/app")
h.ok(s2:save() == true, "save reports success")
local before = table.concat(vim.fn.readfile(guarded_dir .. "/projects.json"), "\n")
s2:upsert(tmp .. "/dev/other")
vim.fn.system({ "chmod", "0500", guarded_dir })
local ok_write = s2:save()
vim.fn.system({ "chmod", "0700", guarded_dir })
h.ok(ok_write == false, "save reports failure instead of raising")
h.ok(type(s2.save_error) == "string", "a failed save reports save_error")
h.eq(table.concat(vim.fn.readfile(guarded_dir .. "/projects.json"), "\n"), before,
  "a failed save leaves the previous file intact")
h.eq(#vim.fn.glob(guarded_dir .. "/*.tmp*", false, true), 0, "a failed save cleans its temporary file")

-- Reload sees exactly what was saved.
local reloaded = store.new({ path = path })
reloaded:load()
h.eq(#reloaded:all(), 2, "a reload sees the saved projects")
h.eq(reloaded:get(tmp .. "/dev/app").notes, "remember the fixture", "notes survive a reload")
h.eq(#reloaded:get(tmp .. "/dev/app").todos, 2, "todos survive a reload")

h.ok(reloaded:remove(tmp .. "/dev/other"), "remove reports the removal")
h.eq(#reloaded:all(), 1, "remove drops the project")
h.ok(reloaded:get(tmp .. "/dev/other") == nil, "remove keeps no ghost entry")

-- Canonical paths: a trailing slash and `..` resolve to the same project.
reloaded:upsert(repo .. "/src/../")
h.eq(#reloaded:all(), 1, "a non-canonical path resolves to the existing entry")

s.save_error = nil
s:load()
h.eq(s.load_error, nil, "a successful load clears load_error")

h.finish()
