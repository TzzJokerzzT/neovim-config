-- Git decoration for the selector: branch, dirty flag and divergence.
--
-- Everything is best effort: a directory outside git, a missing binary or a
-- slow repository only hides the decoration. Results are cached per root for
-- `git.ttl` seconds so a redraw never shells out on every keystroke.

local M = {}

local cache = {}

local function config()
  return require("projects.config").get()
end

local function default_exec(argv, cwd)
  local ok, system = pcall(function()
    return vim.system(argv, { cwd = cwd, text = true, timeout = 3000 })
  end)
  if not ok or not system then
    return nil
  end
  local ok_wait, result = pcall(system.wait, system, 3000)
  if not ok_wait or not result then
    return nil
  end
  return { code = result.code, stdout = result.stdout or "", stderr = result.stderr or "" }
end

local function run(exec, argv, cwd)
  local ok, result = pcall(exec, argv, cwd)
  if not ok or type(result) ~= "table" then
    return nil
  end
  return result
end

local function trim(value)
  return (tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.clear()
  cache = {}
end

---Git state of `path`.
---@param path string
---@param opts table|nil { exec, refresh }
---@return table|nil { root, branch, dirty, ahead, behind }
function M.info(path, opts)
  opts = opts or {}
  if not config().git.enabled then
    return nil
  end
  if type(path) ~= "string" or path == "" then
    return nil
  end
  if vim.fn.isdirectory(path) == 0 then
    return nil
  end

  local canonical = require("projects.detect").canonical(path)
  local now = os.time()
  local ttl = config().git.ttl or 5
  local hit = cache[canonical]
  if hit and not opts.refresh and (now - hit.at) < ttl then
    return hit.value
  end

  local exec = opts.exec or default_exec
  local top = run(exec, { "git", "-C", canonical, "rev-parse", "--show-toplevel" }, canonical)
  if not top or top.code ~= 0 then
    cache[canonical] = { at = now, value = nil }
    return nil
  end

  local root = trim(top.stdout)
  if root == "" then
    root = canonical
  end
  local branch = run(exec, { "git", "-C", root, "rev-parse", "--abbrev-ref", "HEAD" }, root)
  local branch_name = nil
  if branch and branch.code == 0 then
    branch_name = trim(branch.stdout)
    if branch_name == "" or branch_name == "HEAD" then
      branch_name = nil
    end
  end
  if not branch_name then
    -- A repository with no commit yet still knows its branch.
    local symbolic = run(exec, { "git", "-C", root, "symbolic-ref", "--short", "HEAD" }, root)
    if symbolic and symbolic.code == 0 and trim(symbolic.stdout) ~= "" then
      branch_name = trim(symbolic.stdout)
    end
  end
  local status = run(exec, { "git", "-C", root, "status", "--porcelain" }, root)
  local counts = run(exec, { "git", "-C", root, "rev-list", "--left-right", "--count", "HEAD...@{upstream}" }, root)

  local ahead, behind = 0, 0
  if counts and counts.code == 0 then
    local left, right = tostring(counts.stdout):match("(%d+)%s+(%d+)")
    ahead = tonumber(left) or 0
    behind = tonumber(right) or 0
  end

  local value = {
    root = root,
    branch = branch_name,
    dirty = status ~= nil and status.code == 0 and trim(status.stdout) ~= "",
    ahead = ahead,
    behind = behind,
  }
  cache[canonical] = { at = now, value = value }
  return value
end

return M
