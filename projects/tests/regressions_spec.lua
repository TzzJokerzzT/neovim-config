-- Regression probes from the independent review of S8, S16, S18, S23 and S25.
-- Each one fails on the behaviour that was wrong, not on an implementation
-- detail: a remote task must really go through ssh, `--` must precede the host,
-- a row must never block on git or ssh, and the documented API and design
-- options must exist.
--
-- Run: nvim -l tests/regressions_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

local tmp = h.tmpdir()
local config = require("projects.config")
config.setup({ data_dir = tmp .. "/data", git = { enabled = true, ttl = 60 } })
local projects = require("projects")

-- ── S23: the documented API surface exists ────────────────────────────────
h.section("api surface")
for _, name in ipairs({ "todos", "hooks", "remote", "tasks", "session", "git", "statusline", "design", "workspaces" }) do
  h.ok(projects[name] ~= nil, "require('projects')." .. name .. " exists")
end
projects.add(tmp)
h.eq(type(projects.todos(tmp)), "table", "todos() lists instead of adding")

local entry = {
  path = "ssh://dev@box/srv/app",
  name = "app",
  remote = { host = "dev@box", path = "/srv/app" },
}

-- ── S18: ssh argv, host validation and remote tasks ───────────────────────
h.section("remote tasks")
local remote = require("projects.remote")
local argv = remote.argv(entry, "make")
local host_at, dash_at
for index, value in ipairs(argv) do
  if value == "dev@box" then
    host_at = index
  end
  if value == "--" then
    dash_at = index
  end
end
h.ok(dash_at ~= nil and host_at ~= nil and dash_at < host_at, "`--` comes before the host")
h.eq(argv[#argv], "cd '/srv/app' && make", "the remote shell line is a single argument")
h.error_from(function()
  remote.argv({ path = "ssh://x", remote = { host = "-oProxyCommand=x", path = "/x" } }, "true")
end, "invalid ssh host")
h.error_from(function()
  remote.argv({ path = "ssh://x", remote = { host = "a b", path = "/x" } }, "true")
end, "invalid ssh host")

local tasks = require("projects.tasks")
local plan = tasks.plan(entry, "build", { tasks = { build = "make" } })
h.eq(type(plan), "table", "a remote task produces a plan")
h.eq(plan.remote, true, "the plan knows it is remote")
h.eq(plan.cwd, nil, "a remote task never runs in the local cwd")
h.eq(plan.argv[1], "ssh", "a remote task is executed by ssh, not by a local shell")
h.eq(plan.argv[#plan.argv], "cd '/srv/app' && make", "the remote command is quoted once")
h.ok(tasks.executable(entry, "build", { tasks = { build = "make" } }):find("^ssh "), "executable() renders the ssh line")

local local_plan = tasks.plan({ path = tmp, name = "local" }, "build", { tasks = { build = "make" } })
h.eq(local_plan.argv, "make", "a local task stays a plain command")
h.eq(local_plan.cwd, tmp, "a local task runs in the project root")
h.eq(local_plan.remote, false, "a local plan is not remote")

-- ── S8: fzf-lua gets a README/tree preview ────────────────────────────────
h.section("fzf preview")
local fzf_opts, fzf_items
package.preload["fzf-lua"] = function()
  return {
    fzf_exec = function(items, opts)
      fzf_items, fzf_opts = items, opts
    end,
  }
end
package.loaded["fzf-lua"] = nil
local chosen
require("projects.picker").pick({
  { path = tmp .. "/alpha", name = "alpha", tags = {} },
  { path = tmp .. "/beta", name = "beta", tags = {} },
}, {
  picker = "fzf-lua",
  on_select = function(item)
    chosen = item
  end,
})
package.preload["fzf-lua"] = nil
package.loaded["fzf-lua"] = nil

h.ok(type(fzf_opts) == "table", "the fzf adapter dispatches with options")
h.eq(fzf_opts.previewer, nil, "the fzf adapter no longer relies on the bare builtin previewer")
local preview_command = fzf_opts.fzf_opts and fzf_opts.fzf_opts["--preview"] or ""
h.ok(preview_command:find("README.md", 1, true) ~= nil, "the fzf preview reads the README")
h.ok(preview_command:find('find "$p" -mindepth 1 -maxdepth', 1, true) ~= nil, "the fzf preview falls back to a bounded file tree")
h.ok(preview_command:find("-not -path \"*/.\"", 1, true) == nil and preview_command:find("*/.*", 1, true) ~= nil,
  "the fzf tree hides dot directories")
h.ok(preview_command:find("node_modules", 1, true) ~= nil, "the fzf tree skips node_modules")
h.ok(preview_command:find("head -n ", 1, true) ~= nil, "the fzf preview is bounded")
h.ok(fzf_opts.fzf_opts["--with-nth"] ~= nil, "the path stays in the item without being displayed")
h.ok(fzf_items[1]:find(tmp .. "/alpha", 1, true) == 1, "each item starts with the project path")
fzf_opts.actions["default"]({ fzf_items[2] })
h.eq(chosen and chosen.name, "beta", "the fzf action maps the line back to the entry")

-- ── S16: a row must never block on git or ssh ─────────────────────────────
h.section("non-blocking rows")
local repo = tmp .. "/gitrepo"
vim.fn.mkdir(repo .. "/.git", "p")
h.write(repo .. "/.git/HEAD", "ref: refs/heads/main")
local git = require("projects.git")
git.clear()

local real_system = vim.system
vim.system = function(a, o, cb)
  vim.uv.sleep(300)
  return real_system(a, o, cb)
end
local started = vim.uv.hrtime()
local line = require("projects.ui.rows").format({ path = repo, name = "gitrepo", tags = {} }, {})
local elapsed = (vim.uv.hrtime() - started) / 1e6
vim.system = real_system
git.clear()
h.ok(elapsed < 100, string.format("the row does not block on git (%.0f ms)", elapsed))
h.ok(line:find("gitrepo", 1, true) ~= nil, "the row still renders the name without cached git data")
h.eq(git.cached(repo), nil, "an empty cache yields no branch instead of blocking")

-- The prefetch fills the cache without touching the render path.
local exec, calls = (function()
  local recorded = {}
  return function(argv, cwd)
    recorded[#recorded + 1] = argv
    local joined = table.concat(argv, " ")
    if joined:find("--show-toplevel", 1, true) then
      return { code = 0, stdout = repo .. "\n", stderr = "" }
    end
    if joined:find("status --porcelain=v2 --branch", 1, true) then
      return { code = 0, stdout = "# branch.head main\n? x\n", stderr = "" }
    end
    return { code = 1, stdout = "", stderr = "?" }
  end, recorded
end)()
local done = false
git.prefetch({ repo }, function()
  done = true
end, { exec = exec })
h.eq(done, true, "prefetch calls back once it is done")
h.eq(#calls, 2, "prefetch runs one root probe and one status")
local warm = require("projects.ui.rows").format({ path = repo, name = "gitrepo", tags = {} }, {})
h.ok(warm:find("main", 1, true) ~= nil, "the row shows the branch from the cache")
h.ok(warm:find("+", 1, true) ~= nil, "the row shows a dirty worktree from the cache")
git.clear()

-- ── S25: separators are configurable ──────────────────────────────────────
h.section("design separators")
h.ok(config.defaults.design.separators ~= nil, "design.separators exists")
config.setup({
  data_dir = tmp .. "/data",
  design = { separators = { cursor = "=> ", blank = ":: ", field = " | " } },
})
local row = require("projects.ui.rows").format({ path = repo, name = "sep", tags = { "work" } }, { resolve_git = false })
h.ok(row:find(" | ", 1, true) ~= nil, "the field separator comes from the design")
h.eq(require("projects.ui.rows").cursor_line({ path = repo, name = "sep", tags = {} }, { resolve_git = false }, true):sub(1, 3), "=> ",
  "the selected row uses the configured cursor separator")
h.eq(require("projects.ui.rows").cursor_line({ path = repo, name = "sep", tags = {} }, { resolve_git = false }, false):sub(1, 3), ":: ",
  "an unselected row uses the configured blank separator")
config.setup({ data_dir = tmp .. "/data" })

-- ── S16: the prefetch callback sees the cache already written ──────────────
h.section("prefetch ordering")
local repoA, repoB = tmp .. "/ordA", tmp .. "/ordB"
h.write(repoA .. "/.git/HEAD", "ref: refs/heads/a")
h.write(repoB .. "/.git/HEAD", "ref: refs/heads/b")
local seen
local exec2 = function(argv)
  local joined = table.concat(argv, " ")
  if joined:find("--show-toplevel", 1, true) then
    return { code = 0, stdout = argv[3] .. "\n", stderr = "" }
  end
  return { code = 0, stdout = "# branch.head cached\n", stderr = "" }
end
local seen_at_render = nil
git.prefetch({ repoA, repoB }, function()
  seen_at_render = {
    require("projects.ui.rows").format({ path = repoA, name = "ordA", tags = {} }, {}),
    require("projects.ui.rows").format({ path = repoB, name = "ordB", tags = {} }, {}),
  }
  seen = { git.cached(repoA), git.cached(repoB) }
end, { exec = exec2 })
h.ok(seen ~= nil, "prefetch calls back")
h.ok(seen and seen[1] ~= nil and seen[2] ~= nil, "every project is cached before the callback runs")
h.ok(seen_at_render ~= nil and seen_at_render[2]:find("cached", 1, true) ~= nil,
  "a render inside the callback already sees the last project's branch")
git.clear()

-- ── S25: the window itself honours the cursor and blank separators ────────
h.section("window separators")
config.setup({
  data_dir = tmp .. "/data",
  design = { separators = { cursor = "=> ", blank = ":: ", field = " | " } },
})
local handle = require("projects.ui.window").open({
  { path = tmp, name = "s1", tags = {} },
  { path = tmp .. "/nowhere", name = "s2", tags = {} },
}, {})
local window_lines = vim.api.nvim_buf_get_lines(handle.buf, 0, 2, false)
h.eq(window_lines[1]:sub(1, 3), "=> ", "the window uses the configured cursor separator")
h.eq(window_lines[2]:sub(1, 3), ":: ", "the window uses the configured blank separator")
h.ok(window_lines[1]:find(" | ", 1, true) ~= nil, "the window uses the configured field separator")
handle.close()
config.setup({ data_dir = tmp .. "/data" })

h.finish()
