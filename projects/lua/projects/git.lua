-- Git decoration for the selector: branch, dirty flag and divergence.
--
-- Two contracts, deliberately separated:
--
--   * `info()` is synchronous and explicit: callers that want a fresh answer
--     (the Lua API, a task, a spec) pay for it.
--   * `cached()` never runs a process, so a row can be rendered on every
--     keystroke; `prefetch()` refreshes the cache in the background and calls
--     back when it is done.
--
-- One `git status --porcelain=v2 --branch` gives branch, divergence and
-- dirtiness together, so a cold project costs two processes, not four.
-- A directory outside git, a missing binary or a failing command only hides
-- the decoration.

local M = {}

local cache = {}
local inflight = {}

local function config()
  return require("projects.config").get()
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function default_exec(argv, cwd, callback)
  local options = { cwd = cwd, text = true, timeout = 4000 }
  if callback then
    local ok, handle = pcall(vim.system, argv, options, function(result)
      vim.schedule(function()
        callback(result and { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" } or nil)
      end)
    end)
    if not ok or not handle then
      callback(nil)
    end
    return
  end

  local ok, system = pcall(vim.system, argv, options)
  if not ok or not system then
    return nil
  end
  local ok_wait, result = pcall(system.wait, system, 4000)
  if not ok_wait or not result then
    return nil
  end
  return { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" }
end

---Parse `git status --porcelain=v2 --branch` output.
---@param root string
---@param stdout string
---@return table
function M.parse_status(root, stdout)
  local value = { root = root, branch = nil, dirty = false, ahead = 0, behind = 0 }
  for line in tostring(stdout or ""):gmatch("[^\r\n]+") do
    local head = line:match("^# branch%.head (.+)$")
    if head then
      head = trim(head)
      if head ~= "(detached)" and head ~= "" then
        value.branch = head
      end
    else
      local ahead, behind = line:match("^# branch%.ab %+(%d+) %-(%d+)")
      if ahead then
        value.ahead = tonumber(ahead) or 0
        value.behind = tonumber(behind) or 0
      elseif line:sub(1, 1) ~= "#" and trim(line) ~= "" then
        value.dirty = true
      end
    end
  end
  return value
end

local function store(path, value)
  cache[path] = { at = os.time(), value = value }
  return value
end

local function remember(path, value, callback)
  inflight[path] = nil
  local cached = store(path, value)
  -- The cache must be readable before the callback runs: the callback is what
  -- re-renders the selector, and it has to see this project's decoration.
  if callback then
    callback(cached)
  end
  return cached
end

local function status_argv(root)
  return { "git", "-C", root, "status", "--porcelain=v2", "--branch" }
end

local function finish(exec, canonical, root, callback)
  exec(status_argv(root), root, function(status)
    if not status or status.code ~= 0 then
      return remember(canonical, nil, callback)
    end
    remember(canonical, M.parse_status(root, status.stdout), callback)
  end)
end

local function collect(exec, canonical, callback)
  exec({ "git", "-C", canonical, "rev-parse", "--show-toplevel" }, canonical, function(top)
    if not top or top.code ~= 0 then
      return remember(canonical, nil, callback)
    end
    local root = trim(top.stdout)
    if root == "" then
      root = canonical
    end
    finish(exec, canonical, root, callback)
  end)
end

function M.clear()
  cache = {}
  inflight = {}
end

---Last known git state of `path`. Never runs a process.
---@param path string
---@return table|nil
function M.cached(path)
  if not config().git.enabled then
    return nil
  end
  local hit = cache[require("projects.detect").canonical(path)]
  return hit and hit.value or nil
end

---Whether `path` needs a background refresh.
---@param path string
---@return boolean
function M.stale(path)
  if not config().git.enabled then
    return false
  end
  local canonical = require("projects.detect").canonical(path)
  if inflight[canonical] then
    return false
  end
  local hit = cache[canonical]
  if not hit then
    return true
  end
  return (os.time() - hit.at) >= (config().git.ttl or 5)
end

---Git state of `path`, running git now.
---@param path string
---@param opts table|nil { exec, refresh }
---@return table|nil
function M.info(path, opts)
  opts = opts or {}
  if not config().git.enabled then
    return nil
  end
  if type(path) ~= "string" or path == "" or vim.fn.isdirectory(path) == 0 then
    return nil
  end
  local canonical = require("projects.detect").canonical(path)
  if not opts.refresh and not M.stale(path) then
    local hit = cache[canonical]
    if hit then
      return hit.value
    end
  end

  local exec = opts.exec
  if exec then
    local value
    collect(function(argv, cwd, callback)
      local ok, result = pcall(exec, argv, cwd)
      callback(ok and result or nil)
      return result
    end, canonical, function(result)
      value = result
    end)
    return value
  end

  local top = default_exec({ "git", "-C", canonical, "rev-parse", "--show-toplevel" }, canonical)
  if not top or top.code ~= 0 then
    return remember(canonical, nil)
  end
  local root = trim(top.stdout)
  if root == "" then
    root = canonical
  end
  local status = default_exec(status_argv(root), root)
  if not status or status.code ~= 0 then
    return remember(canonical, nil)
  end
  return remember(canonical, M.parse_status(root, status.stdout))
end

---Refresh up to `limit` projects in the background, then call `done` once.
---Calls `done` synchronously when nothing is stale.
---@param paths string[]
---@param done function|nil
---@param opts table|nil { exec, limit }
function M.prefetch(paths, done, opts)
  opts = opts or {}
  done = done or function() end
  if not config().git.enabled then
    return done()
  end
  local limit = opts.limit or 20
  local queue = {}
  for _, path in ipairs(paths or {}) do
    if #queue < limit and type(path) == "string" and vim.fn.isdirectory(path) == 1 and M.stale(path) then
      queue[#queue + 1] = require("projects.detect").canonical(path)
    end
  end
  if #queue == 0 then
    return done()
  end

  local exec = opts.exec
  local pending = #queue
  for _, canonical in ipairs(queue) do
    inflight[canonical] = true
    local runner
    if exec then
      runner = function(argv, cwd, callback)
        local ok, result = pcall(exec, argv, cwd)
        callback(ok and result or nil)
      end
    else
      runner = default_exec
    end
    collect(runner, canonical, function()
      pending = pending - 1
      if pending == 0 then
        done()
      end
    end)
  end
end

return M
