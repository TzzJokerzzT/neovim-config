-- Remote projects over ssh.
--
-- A remote entry carries `remote = { host, path }`; its `path` is a display
-- identifier (`ssh://host/path`). Commands are built as an argv list so the
-- remote path is quoted exactly once, the host cannot be split, and `--` keeps
-- an ssh option-looking host from being parsed as a flag.

local M = {}

local function config()
  return require("projects.config").get()
end

---@param entry table|nil
---@return boolean
function M.is_remote(entry)
  return type(entry) == "table"
    and type(entry.remote) == "table"
    and type(entry.remote.host) == "string"
    and entry.remote.host ~= ""
end

---POSIX single-quote escaping: `a b'c` becomes `'a b'\''c'`.
---@param value string
---@return string
function M.quote(value)
  return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

---Shell line that runs `command` inside the remote project directory.
---@param entry table
---@param command string
---@return string
function M.command(entry, command)
  if not M.is_remote(entry) then
    return command
  end
  return string.format("cd %s && %s", M.quote(entry.remote.path or "."), command)
end

---argv list for `ssh` running one command in the remote project directory.
---@param entry table
---@param command string
---@return string[]
function M.argv(entry, command)
  local args = { "ssh" }
  for _, value in ipairs(config().remote.ssh_args or {}) do
    args[#args + 1] = value
  end
  args[#args + 1] = entry.remote.host
  args[#args + 1] = "--"
  args[#args + 1] = M.command(entry, command)
  return args
end

local function default_exec(argv)
  local ok, system = pcall(function()
    return vim.system(argv, { text = true, timeout = 15000 })
  end)
  if not ok or not system then
    return nil
  end
  local ok_wait, result = pcall(system.wait, system, 15000)
  if not ok_wait or not result then
    return nil
  end
  return { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" }
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

---Branch and status of a remote project.
---@param entry table
---@param opts table|nil { exec }
---@return table
function M.info(entry, opts)
  opts = opts or {}
  local exec = opts.exec or default_exec
  local result = { remote = true }
  local ok_branch, branch_result = pcall(exec, M.argv(entry, "git rev-parse --abbrev-ref HEAD"))
  if ok_branch and type(branch_result) == "table" and branch_result.code == 0 then
    result.branch = trim(branch_result.stdout)
  end
  local ok_status, status_result = pcall(exec, M.argv(entry, "git status --porcelain"))
  if ok_status and type(status_result) == "table" then
    result.dirty = status_result.code == 0 and trim(status_result.stdout) ~= ""
  end
  return result
end

---Mark a remote project as entered: open a terminal on the host and keep the
---local cwd alone (S18).
---@param entry table
---@return boolean
function M.enter(entry)
  if not M.is_remote(entry) then
    return false
  end
  if not config().remote.enabled then
    vim.notify("[projects] remote projects are disabled", vim.log.levels.WARN)
    return false
  end
  vim.g.projects_current_path = entry.path
  vim.notify(
    string.format("[projects] %s is remote (%s): tasks and git run over ssh", entry.name or entry.path, entry.remote.host),
    vim.log.levels.INFO
  )
  return true
end

return M
