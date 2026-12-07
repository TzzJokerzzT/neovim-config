-- Preview lines for a project: the README when there is one, a bounded file
-- tree otherwise (S8). Pure reading: nothing is executed and nothing is cached
-- beyond the call.

local M = {}

local function config()
  return require("projects.config").get()
end

local function read_head(path, limit)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local lines = {}
  for line in fd:lines() do
    lines[#lines + 1] = line
    if limit and #lines >= limit then
      break
    end
  end
  fd:close()
  while #lines > 0 and lines[#lines]:match("^%s*$") do
    lines[#lines] = nil
  end
  return lines
end

local function find_readme(root, names)
  if vim.fn.isdirectory(root) == 0 then
    return nil
  end
  for _, name in ipairs(names or {}) do
    local candidate = root .. "/" .. name
    if vim.fn.filereadable(candidate) == 1 then
      return candidate
    end
  end
  return nil
end

local IGNORED = {
  [".git"] = true,
  ["node_modules"] = true,
  [".venv"] = true,
  ["target"] = true,
  ["dist"] = true,
  ["build"] = true,
}

local function collect(dir, level, depth, lines, limit)
  if level > depth or #lines >= limit then
    return
  end
  local ok, iterator = pcall(vim.fs.dir, dir)
  if not ok or not iterator then
    return
  end
  local entries = {}
  for name, kind in iterator do
    if not IGNORED[name] and name:sub(1, 1) ~= "." then
      entries[#entries + 1] = { name = name, kind = kind }
    end
  end
  table.sort(entries, function(a, b)
    if (a.kind == "directory") ~= (b.kind == "directory") then
      return a.kind == "directory"
    end
    return a.name < b.name
  end)
  for _, child in ipairs(entries) do
    if #lines >= limit then
      return
    end
    local is_dir = child.kind == "directory"
    lines[#lines + 1] = string.rep("  ", level - 1) .. child.name .. (is_dir and "/" or "")
    if is_dir then
      collect(dir .. "/" .. child.name, level + 1, depth, lines, limit)
    end
  end
end

---@param entry table project entry
---@param opts table|nil { readme, tree, tree_depth, max_lines, readme_names }
---@return string[]
function M.lines(entry, opts)
  local defaults = config().preview
  opts = vim.tbl_extend("force", defaults, opts or {})
  local root = entry and entry.path
  if type(root) ~= "string" or root == "" then
    return {}
  end
  local limit = opts.max_lines or 200

  if opts.readme then
    local readme = find_readme(root, opts.readme_names)
    if readme then
      local lines = read_head(readme, limit)
      if lines and #lines > 0 then
        return lines
      end
    end
  end

  if opts.tree then
    local lines = {}
    collect(root, 1, opts.tree_depth or 2, lines, limit)
    return lines
  end

  return {}
end

---@param entry table
---@return string|nil absolute path of the previewed README
function M.readme_path(entry, opts)
  opts = vim.tbl_extend("force", config().preview, opts or {})
  return find_readme(entry.path, opts.readme_names)
end

return M
