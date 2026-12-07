-- Folder scanning: discover repositories under one or more roots.
--
-- Never runs at startup (S22). `:ProjectScan` is the only entry point, and it
-- reuses the same marker patterns as the automatic detection (S1).

local M = {}

local function config()
  return require("projects.config").get()
end

local function ignored_set(opts)
  local set = {}
  for _, name in ipairs(opts.ignored or config().scan.ignored or {}) do
    set[name] = true
  end
  return set
end

local function has_marker(dir)
  local patterns = config().roots
  for _, pattern in ipairs(patterns) do
    local target = dir .. "/" .. pattern
    if vim.fn.filereadable(target) == 1 or vim.fn.isdirectory(target) == 1 then
      return true
    end
    if pattern:find("[%*%?%[]") and #vim.fn.glob(target, false, true) > 0 then
      return true
    end
  end
  return false
end

local function entries(dir)
  local ok, iterator = pcall(vim.fs.dir, dir)
  if not ok or not iterator then
    return {}
  end
  local result = {}
  for name, kind in iterator do
    result[#result + 1] = { name = name, kind = kind }
  end
  table.sort(result, function(a, b)
    return a.name < b.name
  end)
  return result
end

local function walk(dir, level, depth, ignored, found)
  if level > depth then
    return found
  end
  if has_marker(dir) then
    found[#found + 1] = dir
  end
  if level == depth then
    return found
  end
  for _, child in ipairs(entries(dir)) do
    if child.kind == "directory" and not ignored[child.name] and child.name:sub(1, 1) ~= "." then
      walk(dir .. "/" .. child.name, level + 1, depth, ignored, found)
    end
  end
  return found
end

---Detected project roots under `paths`, sorted.
---@param paths string[]
---@param opts table|nil { depth, ignored }
---@return string[]
function M.find(paths, opts)
  opts = opts or {}
  local depth = opts.depth or config().scan.depth or 4
  local ignored = ignored_set(opts)
  local found = {}
  local seen = {}
  for _, root in ipairs(paths or {}) do
    local canonical = require("projects.detect").canonical(vim.fn.expand(root))
    if vim.fn.isdirectory(canonical) == 1 then
      for _, dir in ipairs(walk(canonical, 1, depth, ignored, {})) do
        if not seen[dir] then
          seen[dir] = true
          found[#found + 1] = dir
        end
      end
    end
  end
  table.sort(found)
  return found
end

---Find and register every project under `paths`.
---@param paths string[]
---@param opts table|nil { depth, ignored, store, save, names }
---@return table { added: integer, projects: string[] }
function M.run(paths, opts)
  opts = opts or {}
  local store = opts.store or require("projects.store").instance()
  local projects = M.find(paths, opts)
  local added = 0
  for _, path in ipairs(projects) do
    if not store:get(path) then
      added = added + 1
    end
    store:upsert(path, opts.names and opts.names[path] or nil)
  end
  if opts.save ~= false then
    require("projects.store").persist(store)
  end
  pcall(require("projects.ui.rows").prefetch, vim.tbl_map(function(path)
    return { path = path }
  end, projects))
  return { added = added, projects = projects }
end

return M
