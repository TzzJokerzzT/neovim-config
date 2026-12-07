-- Remote projects over ssh.
--
-- A remote entry carries `remote = { host, path }`; its `path` is a display
-- identifier (`ssh://host/path`). Commands are built as an argv list so the
-- remote path is quoted exactly once and `--` ends the option list *before*
-- the host, which is what keeps an option-looking host from being parsed as a
-- flag. `info()` is explicit and synchronous; `cached()`/`prefetch()` feed the
-- selector without ever blocking a redraw.

local M = {}

local cache = {}
local inflight = {}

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
---`--` comes before the host so a host starting with `-` is never an option,
---and the remote shell line is the last, single argument.
---@param entry table
---@param command string
---@return string[]
function M.argv(entry, command)
  local host = entry.remote.host or ""
  if host == "" or host:find("%s") or host:find("^%-") then
    error(string.format("[projects] invalid ssh host %q in %s", host, tostring(entry.path)), 0)
  end
  local args = { "ssh" }
  for _, value in ipairs(config().remote.ssh_args or {}) do
    args[#args + 1] = value
  end
  args[#args + 1] = "--"
  args[#args + 1] = host
  args[#args + 1] = M.command(entry, command)
  return args
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function default_exec(argv, _cwd, callback)
  if callback then
    local ok, handle = pcall(vim.system, argv, { text = true, timeout = 15000 }, function(result)
      vim.schedule(function()
        callback(result and { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" } or nil)
      end)
    end)
    if not ok or not handle then
      callback(nil)
    end
    return
  end
  local ok, system = pcall(vim.system, argv, { text = true, timeout = 15000 })
  if not ok or not system then
    return nil
  end
  local ok_wait, result = pcall(system.wait, system, 15000)
  if not ok_wait or not result then
    return nil
  end
  return { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" }
end

local function parse(exec, entry, done)
  local result = { remote = true }
  exec(M.argv(entry, "git status --porcelain=v2 --branch"), nil, function(status)
    if not status or status.code ~= 0 then
      done(result)
      return
    end
    for line in tostring(status.stdout):gmatch("[^\r\n]+") do
      local head = line:match("^# branch%.head (.+)$")
      if head then
        head = trim(head)
        if head ~= "(detached)" and head ~= "" then
          result.branch = head
        end
      elseif line:sub(1, 1) ~= "#" and trim(line) ~= "" then
        result.dirty = true
      end
    end
    done(result)
  end)
end

---Branch and status of a remote project, running ssh now.
---@param entry table
---@param opts table|nil { exec }
---@return table
function M.info(entry, opts)
  opts = opts or {}
  if not M.is_remote(entry) then
    return { remote = false }
  end
  local value
  local exec = opts.exec
  if exec then
    parse(function(argv, cwd, callback)
      local ok, result = pcall(exec, argv, cwd)
      callback(ok and result or nil)
    end, entry, function(result)
      value = result
    end)
  else
    parse(default_exec, entry, function(result)
      value = result
    end)
  end
  value = value or { remote = true }
  cache[entry.path] = { at = os.time(), value = value }
  return value
end

---Last known remote state. Never runs ssh.
---@param entry table|string
---@return table|nil
function M.cached(entry)
  local key = type(entry) == "table" and entry.path or entry
  local hit = cache[key]
  return hit and hit.value or nil
end

function M.clear()
  cache = {}
  inflight = {}
end

---Refresh remote decorations in the background, then call `done` once.
---@param entries table[]
---@param done function|nil
---@param opts table|nil { exec }
function M.prefetch(entries, done, opts)
  opts = opts or {}
  done = done or function() end
  local queue = {}
  for _, entry in ipairs(entries or {}) do
    if M.is_remote(entry) and not inflight[entry.path] then
      queue[#queue + 1] = entry
    end
  end
  if #queue == 0 then
    return done()
  end
  local exec = opts.exec or default_exec
  local pending = #queue
  for _, entry in ipairs(queue) do
    inflight[entry.path] = true
    parse(function(argv, cwd, callback)
      if opts.exec then
        local ok, result = pcall(exec, argv, cwd)
        callback(ok and result or nil)
      else
        exec(argv, cwd, callback)
      end
    end, entry, function(result)
      cache[entry.path] = { at = os.time(), value = result }
      inflight[entry.path] = nil
      pending = pending - 1
      if pending == 0 then
        done()
      end
    end)
  end
end

---Mark a remote project as entered: no local cwd change (S18).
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
