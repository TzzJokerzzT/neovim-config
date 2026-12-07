-- Specs for projects/init.lua (the public API) and plugin/projects.lua (the
-- user commands), plus the lazy-loading contract of S22.
-- Run: nvim -l tests/api_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

local tmp = h.tmpdir()
local config = require("projects.config")
config.setup({ data_dir = tmp .. "/data" })

local repo = tmp .. "/dev/alpha"
h.write(repo .. "/package.json", "{}")
h.write(repo .. "/src/main.lua", "return 1")
local repo_two = tmp .. "/dev/beta"
h.write(repo_two .. "/README.md", "# Beta")

-- ── setup: lazy and validated ──────────────────────────────────────────────
h.section("setup")
local projects = require("projects")

local detect = require("projects.detect")
local original_root = detect.root
local root_calls = 0
detect.root = function(...)
  root_calls = root_calls + 1
  return original_root(...)
end

projects.setup({ data_dir = tmp .. "/lazy-data", session = { enabled = false } })
h.eq(root_calls, 0, "setup neither detects roots nor scans the disk")
h.eq(vim.fn.filereadable(tmp .. "/lazy-data/projects.json"), 0, "setup does not create the registry file")
h.eq(#vim.api.nvim_get_autocmds({ group = "ProjectsAutoSwitch" }), 0, "setup installs no autocmd while auto_switch is off")
h.eq(#vim.api.nvim_get_autocmds({ group = "ProjectsLifecycle" }), 1, "setup installs the session-on-exit hook")

projects.setup({ data_dir = tmp .. "/lazy-data", scope = "window", session = { enabled = false } })
h.eq(projects.config().scope, "window", "setup applies the options")
h.error_from(function()
  projects.setup({ scope = "nope" })
end, "scope")

projects.setup({ data_dir = tmp .. "/data", session = { enabled = false }, scope = "global" })
detect.root = original_root

-- ── registry operations through the public API ─────────────────────────────
h.section("api")
projects.add(repo)
projects.add({ path = repo_two, tags = { "personal" } })
h.eq(#projects.list(), 2, "add registers projects")
h.eq(projects.get(repo).name, "alpha", "get returns the entry")
h.ok(projects.detect_root(repo .. "/src/main.lua") == repo, "detect_root is part of the API")

projects.open(repo)
h.eq(vim.fn.getcwd(), repo, "open enters the project")
h.eq(projects.current() and projects.current().path, repo, "current reports the entered project")
h.eq(projects.statusline(), projects.config().statusline.format:gsub("{icon}", projects.config().statusline.icon)
  :gsub("{name}", "alpha"), "statusline composes the configured template")

projects.pin(repo)
h.eq(projects.list()[1].path, repo, "pin moves the project to the top")
projects.unpin(repo)
h.eq(projects.get(repo).pinned, false, "unpin clears the flag")

projects.tag(repo, "work")
projects.tag(repo, "personal")
h.eq(table.concat(projects.get(repo).tags, ","), "personal,work", "tag adds a tag")
projects.untag(repo, "personal")
h.eq(table.concat(projects.get(repo).tags, ","), "work", "untag removes it")

projects.notes(repo, "check the fixtures")
h.eq(projects.get(repo).notes, "check the fixtures", "notes round-trip through the API")
projects.todo(repo, "write docs")
h.eq(#projects.todo(repo), 1, "todo lists the project todos")

h.eq(#projects.files("add", repo, repo .. "/src/main.lua"), 1, "files adds a pinned file relative to the root")
h.eq(projects.files("list", repo)[1], "src/main.lua", "files lists it")
h.eq(#projects.files("remove", repo, "src/main.lua"), 0, "files removes it")

h.eq(#projects.workspaces(repo), 0, "workspaces is exposed and empty for a plain repo")

local session_module = require("projects.session")
h.ok(projects.session.save == session_module.save, "the session helpers are exposed")
h.ok(type(projects.tasks.run) == "function", "the task runner is exposed")
h.ok(type(projects.git.info) == "function", "the git reader is exposed")
h.ok(type(projects.picker.pick) == "function", "the picker is exposed")
h.eq(projects.design().layout, "float", "the design table is exposed")

projects.remove(repo_two)
h.eq(#projects.list(), 1, "remove drops a project")
h.eq(projects.remove(repo_two), false, "remove reports a miss")

-- ── User events ────────────────────────────────────────────────────────────
h.section("events")
local events = {}
local group = vim.api.nvim_create_augroup("ProjectsSpecEvents", { clear = true })
for _, name in ipairs({ "ProjectsLeave", "ProjectsEnter" }) do
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = name,
    callback = function(args)
      events[#events + 1] = name .. ":" .. tostring(args.data and args.data.path)
    end,
  })
end

projects.add(repo_two)
require("projects.switch").enter(repo_two, {})
projects.open(repo)
h.ok(vim.tbl_contains(events, "ProjectsLeave:" .. repo_two), "leaving fires User ProjectsLeave")
h.ok(vim.tbl_contains(events, "ProjectsEnter:" .. repo), "entering fires User ProjectsEnter")

-- ── commands ───────────────────────────────────────────────────────────────
h.section("commands")
vim.cmd("runtime plugin/projects.lua")
for _, name in ipairs({
  "Projects",
  "ProjectAdd",
  "ProjectRemove",
  "ProjectScan",
  "ProjectPin",
  "ProjectTag",
  "ProjectFiles",
  "ProjectNote",
  "ProjectTodo",
  "ProjectTask",
  "ProjectWorkspace",
  "ProjectSession",
}) do
  h.eq(vim.fn.exists(":" .. name), 2, "command :" .. name .. " is defined")
end

local fresh = tmp .. "/dev/gamma"
h.write(fresh .. "/go.mod", "module gamma")
vim.cmd("ProjectAdd " .. vim.fn.fnameescape(fresh))
h.ok(projects.get(fresh) ~= nil, ":ProjectAdd registers a directory")
vim.cmd("ProjectRemove " .. vim.fn.fnameescape(fresh))
h.eq(projects.get(fresh), nil, ":ProjectRemove drops it")

local scanned = tmp .. "/scanroot"
h.write(scanned .. "/one/package.json", "{}")
h.write(scanned .. "/two/.gitignore", "x")
vim.fn.mkdir(scanned .. "/two/.git", "p")
vim.cmd("ProjectScan " .. vim.fn.fnameescape(scanned))
h.ok(projects.get(scanned .. "/one") ~= nil, ":ProjectScan registers a discovered project")
h.ok(projects.get(scanned .. "/two") ~= nil, ":ProjectScan registers a second one")

vim.cmd("cd " .. vim.fn.fnameescape(repo))
vim.cmd("ProjectPin")
h.eq(projects.get(repo).pinned, true, ":ProjectPin pins the current project")
vim.cmd("ProjectPin")
h.eq(projects.get(repo).pinned, false, ":ProjectPin toggles")

vim.cmd("ProjectTag work")
h.ok(vim.tbl_contains(projects.get(repo).tags, "work"), ":ProjectTag tags the current project")

vim.cmd("ProjectNote remember this")
h.eq(projects.get(repo).notes, "remember this", ":ProjectNote stores a note")

local todos_before = #projects.get(repo).todos
vim.cmd("ProjectTodo ship it")
h.eq(#projects.get(repo).todos, todos_before + 1, ":ProjectTodo adds a todo")

h.write(repo .. "/.project.json", vim.json.encode({ tasks = { check = "echo task-api" } }))
h.eq(projects.tasks.command({ path = repo }, "check"), "echo task-api", "tasks.command reads the project tasks")
vim.cmd("ProjectTask check")
local ran = vim.wait(3000, function()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buftype == "terminal" then
      local output = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      if output:find("task%-api") then
        return true
      end
    end
  end
  return false
end, 20)
h.ok(ran, ":ProjectTask runs the declared task in a terminal")

projects.setup({ data_dir = tmp .. "/data", session = { enabled = true } })
vim.cmd("ProjectSession save")
h.ok(vim.fn.filereadable(require("projects.session").path({ path = repo })) == 1, ":ProjectSession save writes the session")
vim.cmd("ProjectSession delete")
h.eq(require("projects.session").exists({ path = repo }), false, ":ProjectSession delete removes it")

h.eq(vim.fn.exists(":ProjectsSelect"), 0, "no stray command is defined")

-- ── the lazy spec of this configuration ────────────────────────────────────
h.section("lazy spec")
local config_root = vim.fn.stdpath("config")
local spec_path = config_root .. "/lua/plugins/projects.lua"
if vim.fn.filereadable(spec_path) == 1 then
  local chunk = assert(loadfile(spec_path))
  local specs = chunk()
  local entry = specs[1]
  h.eq(entry.lazy, true, "the plugin spec is lazy")
  h.eq(entry.name, "projects", "the plugin spec has a stable name")
  h.ok(type(entry.cmd) == "table" and #entry.cmd > 0, "the plugin spec declares the commands")
  h.eq(entry.dir, config_root .. "/projects", "the plugin spec points at the plugin root")
  h.eq(vim.fn.isdirectory(entry.dir), 1, "the plugin root exists")
  h.ok(type(entry.keys) == "table" and #entry.keys > 0, "the plugin spec declares keys")
else
  h.eq(vim.fn.filereadable(spec_path), 0, "a standalone checkout simply has no configuration lazy spec")
end

h.finish()
