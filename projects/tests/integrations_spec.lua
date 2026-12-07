-- Specs for projects/local_config.lua, projects/tasks.lua, projects/git.lua,
-- projects/remote.lua, projects/statusline.lua and projects/health.lua.
-- Run: nvim -l tests/integrations_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

local tmp = h.tmpdir()
local config = require("projects.config")
local store = require("projects.store")

local repo = tmp .. "/repo"
h.write(repo .. "/package.json", "{}")

local s = store.new({ path = tmp .. "/data/projects.json" })
s:load()
s:upsert(repo)

-- ── local_config: JSON is data, Lua needs trust ────────────────────────────
h.section("local_config")
local local_config = require("projects.local_config")
config.setup({ data_dir = tmp .. "/data" })

h.write(repo .. "/.project.json", vim.json.encode({
  name = "repo-json",
  tags = { "work" },
  tasks = { build = "make all", test = "make test" },
  env = { APP_ENV = "dev" },
}))

local prompted = 0
local data = local_config.apply({ path = repo, name = "repo" }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "once"
  end,
})
h.eq(prompted, 0, "a .project.json is read without any confirmation prompt")
h.eq(data.json and data.json.name, "repo-json", "the JSON settings are available")
h.eq(data.json.tasks.test, "make test", "the JSON tasks are available")
h.eq(data.lua, nil, "no Lua settings without a .nvim.lua")

local marker_file = tmp .. "/executed.txt"
h.write(repo .. "/.nvim.lua", {
  string.format('vim.fn.writefile({ "ran" }, %q)', marker_file),
  'return { theme = "cyberpunk", env = { FROM_LUA = "1" } }',
})
h.eq(vim.fn.filereadable(marker_file), 0, "the Lua config has not run yet")

local denied = local_config.apply({ path = repo }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "deny"
  end,
})
h.eq(denied.lua, nil, "denying the prompt yields no Lua settings")
h.eq(vim.fn.filereadable(marker_file), 0, "denied config is never executed")

local once = local_config.apply({ path = repo }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "once"
  end,
})
h.eq(once.lua and once.lua.theme, "cyberpunk", "a trusted config returns its settings")
h.eq(vim.fn.filereadable(marker_file), 1, "the trusted config executed")
h.eq(s:is_trusted(repo, once.hash), false, "trust once is not persisted")

-- A new process asks again: the cache is per apply call unless injected.
local again = local_config.apply({ path = repo }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "always"
  end,
})
h.eq(again.lua.theme, "cyberpunk", "always trust also returns the settings")
h.eq(s:is_trusted(repo, again.hash), true, "always trust is persisted with the file hash")

local silent = local_config.apply({ path = repo }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "deny"
  end,
})
h.eq(silent.lua and silent.lua.theme, "cyberpunk", "a stored hash is trusted without asking")

h.write(repo .. "/.nvim.lua", { 'return { theme = "changed" }' })
local changed = local_config.apply({ path = repo }, {
  store = s,
  confirm = function()
    prompted = prompted + 1
    return "deny"
  end,
})
h.eq(changed.lua, nil, "a changed file needs a new confirmation")
h.eq(changed.pending, true, "an unconfirmed change is reported as pending")

config.setup({ data_dir = tmp .. "/data", local_config = { enabled = false } })
local disabled = local_config.apply({ path = repo }, { store = s, confirm = function()
  prompted = prompted + 1
  return "always"
end })
h.eq(disabled.json, nil, "disabled local config reads nothing")
config.setup({ data_dir = tmp .. "/data" })

config.setup({ data_dir = tmp .. "/data", local_config = { trust = "always" } })
local forced = local_config.apply({ path = repo }, { store = s, confirm = function()
  prompted = prompted + 1
  return "deny"
end })
h.eq(forced.lua and forced.lua.theme, "changed", "trust = always skips the prompt")
config.setup({ data_dir = tmp .. "/data" })

-- ── tasks: declared commands run in a terminal ─────────────────────────────
h.section("tasks")
local tasks = require("projects.tasks")

config.setup({ data_dir = tmp .. "/data", tasks = { defaults = { run = "echo default-run" } } })
local definitions = tasks.definitions({ path = repo })
h.eq(definitions.test, "make test", "task definitions come from .project.json")
h.eq(definitions.run, "echo default-run", "global defaults fill the gaps")

local captured = {}
local spawned = tasks.run({ path = repo, name = "repo" }, "build", {
  store = s,
  spawn = function(plan)
    captured[#captured + 1] = plan
    return 42
  end,
})
h.ok(spawned, "run reports success when the spawner accepts the plan")
h.eq(captured[1].argv, "make all", "run passes the declared command")
h.eq(captured[1].cwd, repo, "run spawns inside the project root")
h.eq(captured[1].env.APP_ENV, "dev", "task env comes from the project config")
h.eq(captured[1].remote, false, "a local task is not remote")

local missing = tasks.run({ path = repo }, "nope", { store = s, spawn = function() end })
h.eq(missing, false, "an unknown task reports failure")

-- A real terminal run: the buffer shows the output.
config.setup({ data_dir = tmp .. "/data", tasks = { defaults = {} } })
h.write(repo .. "/.project.json", vim.json.encode({ tasks = { hello = "echo task-ok" } }))
tasks.run({ path = repo }, "hello", { store = s })
local terminal_buffer, terminal_output = nil, nil
vim.wait(3000, function()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].buftype == "terminal" then
      terminal_buffer = buf
      terminal_output = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
      if terminal_output:find("task%-ok") then
        return true
      end
    end
  end
  return false
end, 20)
h.ok(terminal_buffer ~= nil, "run opens a terminal buffer")
h.ok(terminal_output ~= nil and terminal_output:find("task%-ok") ~= nil, "the terminal shows the task output")

-- ── git: branch and status for the selector ────────────────────────────────
h.section("git")
local git = require("projects.git")
config.setup({ data_dir = tmp .. "/data", git = { enabled = true, ttl = 60 } })

local function fake_exec(responses)
  local calls = {}
  return function(argv)
    calls[#calls + 1] = argv
    local joined = table.concat(argv, " ")
    for _, response in ipairs(responses) do
      if joined:find(response.match, 1, true) then
        return { code = response.code or 0, stdout = response.stdout or "", stderr = "" }
      end
    end
    return { code = 1, stdout = "", stderr = "unknown" }
  end, calls
end

local exec, calls = fake_exec({
  { match = "--show-toplevel", stdout = repo .. "\n" },
  {
    match = "status --porcelain=v2 --branch",
    stdout = "# branch.oid abc\n# branch.head main\n# branch.ab +2 -1\n1 M. N... src/x.lua\n",
  },
})
local info = git.info(repo, { exec = exec })
h.eq(info.branch, "main", "git reports the current branch")
h.eq(info.dirty, true, "git reports a dirty worktree")
h.eq(info.ahead, 2, "git reports the commits ahead")
h.eq(info.behind, 1, "git reports the commits behind")
h.eq(info.root, repo, "git reports the repository root")

local clean_exec = fake_exec({
  { match = "--show-toplevel", stdout = repo .. "\n" },
  { match = "status --porcelain=v2 --branch", stdout = "# branch.head dev\n" },
})
git.clear()
local clean = git.info(repo, { exec = clean_exec })
h.eq(clean.dirty, false, "a clean worktree is not dirty")
h.eq(clean.ahead, 0, "a missing upstream reports no divergence")

local norepo = git.info(tmp .. "/nowhere", { exec = fake_exec({}) })
h.eq(norepo, nil, "a directory outside git yields nothing")
h.eq(#calls, 2, "a cold project costs two git processes, not four")

-- Cache: the second call reuses the result unless refresh is asked.
local counting_exec, counting_calls = fake_exec({
  { match = "--show-toplevel", stdout = repo .. "\n" },
  { match = "status --porcelain=v2 --branch", stdout = "# branch.head main\n" },
})
git.clear()
git.info(repo, { exec = counting_exec })
local first_count = #counting_calls
git.info(repo, { exec = counting_exec })
h.eq(#counting_calls, first_count, "a cached result avoids new processes")
git.info(repo, { exec = counting_exec, refresh = true })
h.ok(#counting_calls > first_count, "refresh bypasses the cache")
git.clear()

-- Real git, when this machine has it: a temp repository is detected.
if vim.fn.executable("git") == 1 then
  local real = tmp .. "/realrepo"
  vim.fn.mkdir(real, "p")
  vim.fn.system({ "git", "-C", real, "init", "-q", "-b", "main" })
  git.clear()
  local real_info = git.info(real)
  h.ok(real_info ~= nil, "a real git repository is detected")
  h.eq(real_info and real_info.branch, "main", "a real repository reports its branch, even before the first commit")
  h.eq(real_info and real_info.dirty, false, "a fresh repository is clean")
  vim.fn.writefile({ "x" }, real .. "/file.txt")
  git.clear()
  h.eq(git.info(real).dirty, true, "an untracked file makes the worktree dirty")
end

-- ── remote: ssh commands are quoted and never local cwd changes ────────────
h.section("remote")
local remote = require("projects.remote")
config.setup({ data_dir = tmp .. "/data" })

local remote_entry = { path = "ssh://dev@box/srv/my app", name = "app", remote = { host = "dev@box", path = "/srv/my app" } }
h.eq(remote.is_remote(remote_entry), true, "a remote entry is recognised")
h.eq(remote.is_remote({ path = repo }), false, "a local entry is not remote")
h.eq(remote.quote("a b'c"), [['a b'\''c']], "remote paths are shell quoted")

local argv = remote.argv(remote_entry, "git status --porcelain")
h.eq(argv[1], "ssh", "remote commands run through ssh")
local host_index, dash_index
for index, value in ipairs(argv) do
  if value == "dev@box" then
    host_index = index
  end
  if value == "--" then
    dash_index = index
  end
end
h.ok(host_index ~= nil, "the ssh target is the configured host")
h.ok(dash_index ~= nil and host_index ~= nil and dash_index < host_index, "`--` ends the options before the host")
h.eq(argv[#argv], "cd '/srv/my app' && git status --porcelain", "the remote command is the last, single argument")
h.ok(argv[#argv]:find("git status", 1, true) == 1 + #("cd '/srv/my app' && "), "only the remote shell sees the command")
h.eq(remote.command(remote_entry, "make test"), "cd '/srv/my app' && make test", "command builds the remote shell line")
h.eq(remote.command({ path = repo }, "make test"), "make test", "a local project keeps the plain command")

local remote_exec, remote_calls = fake_exec({
  {
    match = "cd '/srv/my app' && git status --porcelain=v2 --branch",
    stdout = "# branch.head feature\n# branch.ab +1 -0\n? x\n",
  },
})
local remote_info = remote.info(remote_entry, { exec = remote_exec })
h.eq(#remote_calls, 1, "remote info uses one ssh round trip")
h.eq(remote_info.remote, true, "remote info is marked as remote")
h.eq(remote_info.branch, "feature", "remote info reports the branch")
h.eq(remote_info.dirty, true, "remote info reports a dirty worktree")

-- ── statusline ─────────────────────────────────────────────────────────────
h.section("statusline")
local statusline = require("projects.statusline")
config.setup({ data_dir = tmp .. "/data", statusline = { icon = "P", format = "{icon}:{name}" } })
s:upsert(repo, { name = "alpha" })
vim.g.projects_current_path = repo
h.eq(statusline.component({ store = s }), "P:alpha", "the statusline shows icon and project name")

config.setup({ data_dir = tmp .. "/data", statusline = { icon = "P", format = "{name}" } })
h.eq(statusline.component({ store = s }), "alpha", "the format template is honoured")

vim.g.projects_current_path = nil
h.eq(statusline.component({ store = s }), "", "without a current project the component is empty")
vim.g.projects_current_path = tmp .. "/unregistered"
h.eq(statusline.component({ store = s }), "unregistered", "an unregistered cwd still names its folder")
vim.g.projects_current_path = nil

-- ── health ─────────────────────────────────────────────────────────────────
h.section("health")
local health = require("projects.health")
local messages = {}
local original = { start = vim.health.start, ok = vim.health.ok, warn = vim.health.warn, error = vim.health.error }
vim.health.start = function(name)
  messages[#messages + 1] = "start:" .. name
end
vim.health.ok = function(text)
  messages[#messages + 1] = "ok:" .. text
end
vim.health.warn = function(text)
  messages[#messages + 1] = "warn:" .. text
end
vim.health.error = function(text)
  messages[#messages + 1] = "error:" .. text
end

config.setup({ data_dir = tmp .. "/data" })
health.check()
local joined = table.concat(messages, "\n")
h.ok(joined:find("start:projects", 1, true) ~= nil, "checkhealth starts the projects section")
h.ok(joined:find("ok:", 1, true) ~= nil, "a healthy setup reports successes")
h.ok(joined:find("vim.ui.select", 1, true) ~= nil, "health mentions the mandatory selector backend")

messages = {}
config.setup({ data_dir = "/proc/definitely-not-writable/pl" })
health.check()
joined = table.concat(messages, "\n")
h.ok(joined:find("error:", 1, true) ~= nil or joined:find("warn:", 1, true) ~= nil,
  "an unwritable data dir is reported")

vim.health.start, vim.health.ok, vim.health.warn, vim.health.error =
  original.start, original.ok, original.warn, original.error

h.finish()
