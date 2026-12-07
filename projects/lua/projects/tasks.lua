-- Per-project tasks: build, test, run and any extra name.
--
-- Definitions come from three places, later ones winning: the global
-- `tasks.defaults`, the project's `.project.json` and its trusted `.nvim.lua`.
-- Reading definitions never prompts; only `local_config.apply()` can ask for
-- trust, and a task only runs when the user asks for it.
--
-- A local task runs in a terminal inside the project root. A remote task runs
-- the same command through `ssh` (see `projects.remote`), never through a local
-- shell, and never changes the local cwd.

local M = {}

local function config()
  return require("projects.config").get()
end

local function local_config()
  local ok, module = pcall(require, "projects.local_config")
  return ok and module or nil
end

local function merged(first, second)
  local result = {}
  for name, command in pairs(first or {}) do
    result[name] = command
  end
  for name, command in pairs(second or {}) do
    result[name] = command
  end
  return result
end

---Task definitions available for `entry`, without prompting.
---@param entry table
---@param opts table|nil
---@return table<string, any>
function M.definitions(entry, opts)
  opts = opts or {}
  local definitions = merged(config().tasks.defaults or {}, opts.tasks or {})
  local module = local_config()
  if module then
    local data = module.read_json(entry)
    definitions = merged(definitions, data and data.tasks)
    local trusted = module.cached(entry)
    definitions = merged(definitions, trusted and trusted.tasks)
  end
  return definitions
end

---Environment for a task: project data first, trusted Lua second.
---@param entry table
---@return table<string, string>
function M.environment(entry)
  local env = {}
  local module = local_config()
  if not module then
    return env
  end
  local data = module.read_json(entry)
  for name, value in pairs((data and data.env) or {}) do
    if type(value) == "string" or type(value) == "number" then
      env[name] = tostring(value)
    end
  end
  local trusted = module.cached(entry)
  for name, value in pairs((trusted and trusted.env) or {}) do
    if type(value) == "string" or type(value) == "number" then
      env[name] = tostring(value)
    end
  end
  return env
end

---Resolved command (string, list or function) for one task name.
---@param entry table
---@param name string
---@param opts table|nil
---@return string|nil
function M.command(entry, name, opts)
  local definitions = M.definitions(entry, opts)
  local command = definitions[name]
  if type(command) == "function" then
    local ok, produced = pcall(command, entry)
    command = ok and produced or nil
  end
  if type(command) == "table" then
    command = table.concat(vim.tbl_map(tostring, command), " ")
  end
  if type(command) ~= "string" or command == "" then
    return nil
  end
  return command
end

---Command to execute for one task: a shell line locally, an ssh run remotely.
---@param entry table
---@param name string
---@param opts table|nil
---@return string|nil
function M.executable(entry, name, opts)
  local command = M.command(entry, name, opts)
  if not command then
    return nil
  end
  local ok_remote, remote = pcall(require, "projects.remote")
  if ok_remote and remote.is_remote(entry) then
    return table.concat(remote.argv(entry, command), " ")
  end
  return command
end

---argv (or shell line) for a task, plus the cwd and env it needs.
---@param entry table
---@param name string
---@param opts table|nil
---@return table|nil
function M.plan(entry, name, opts)
  local command = M.command(entry, name, opts)
  if not command then
    return nil
  end
  local ok_remote, remote = pcall(require, "projects.remote")
  local is_remote = ok_remote and remote.is_remote(entry)
  local argv = command
  local cwd = entry.path
  if is_remote then
    argv = remote.argv(entry, command)
    cwd = nil
  end
  return {
    name = name,
    command = command,
    argv = argv,
    cwd = cwd,
    env = M.environment(entry),
    remote = is_remote,
  }
end

local function default_spawn(plan)
  local terminal = config().tasks.terminal
  local size = terminal.size or 12
  local prefix = terminal.direction == "vertical" and "vertical " or ""
  vim.cmd(string.format("%s%s %dnew", prefix, terminal.position or "botright", size))
  local buffer = vim.api.nvim_get_current_buf()
  vim.bo[buffer].bufhidden = "hide"
  local job = vim.fn.jobstart(plan.argv, {
    term = true,
    cwd = plan.cwd,
    env = next(plan.env) and plan.env or nil,
    on_exit = function()
      if not config().tasks.terminal.auto_close then
        return
      end
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buffer) then
          local windows = vim.fn.win_findbuf(buffer)
          for _, win in ipairs(windows) do
            pcall(vim.api.nvim_win_close, win, true)
          end
        end
      end)
    end,
  })
  if job <= 0 then
    return nil
  end
  vim.cmd.startinsert()
  return job
end

---Run one task for `entry` in a terminal.
---@param entry table
---@param name string
---@param opts table|nil { spawn, tasks, store }
---@return boolean
function M.run(entry, name, opts)
  opts = opts or {}
  local plan = M.plan(entry, name, opts)
  if not plan then
    vim.notify(string.format("[projects] no task %q for %s", name, entry.name or entry.path), vim.log.levels.WARN)
    return false
  end
  local spawn = opts.spawn or default_spawn
  local ok, handle = pcall(spawn, plan)
  if not ok then
    vim.notify(string.format("[projects] task %q failed to start: %s", name, handle), vim.log.levels.ERROR)
    return false
  end
  return handle ~= nil and handle ~= false
end

return M
