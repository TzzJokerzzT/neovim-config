-- Root detection and monorepo workspace discovery.
--
-- Detection walks upward from a file or directory until it finds one of the
-- configured markers. Markers can be a file, a directory or a glob
-- (`*.csproj`). Nothing here touches disk at startup: it only runs when a
-- caller asks for a root.

local M = {}

---@param path string
---@return string
function M.canonical(path)
  if type(path) ~= "string" or path == "" then
    return path
  end
  local expanded = vim.fn.fnamemodify(path, ":p")
  local normalized = vim.fs.normalize(expanded)
  normalized = normalized:gsub("/+$", "")
  if normalized == "" then
    return "/"
  end
  return normalized
end

local function is_glob(pattern)
  return pattern:find("[%*%?%[]") ~= nil
end

local function marker_present(dir, pattern)
  local target = dir .. "/" .. pattern
  if vim.fn.filereadable(target) == 1 or vim.fn.isdirectory(target) == 1 then
    return true
  end
  if is_glob(pattern) then
    return #vim.fn.glob(target, false, true) > 0
  end
  return false
end

---Marker patterns present in `dir`, in configuration order.
---@param dir string
---@param patterns string[]|nil
---@return string[]
function M.markers(dir, patterns)
  patterns = patterns or require("projects.config").get().roots
  local found = {}
  for _, pattern in ipairs(patterns) do
    if marker_present(dir, pattern) then
      found[#found + 1] = pattern
    end
  end
  return found
end

local function start_dir(path)
  local stat = vim.uv.fs_stat(path)
  if stat and stat.type == "directory" then
    return M.canonical(path)
  end
  if stat and stat.type == "file" then
    return M.canonical(vim.fn.fnamemodify(path, ":h"))
  end
  if type(path) == "string" and path:find("%.[%w]+$") then
    return M.canonical(vim.fn.fnamemodify(path, ":h"))
  end
  return M.canonical(path)
end

---Nearest ancestor of `path` that contains a root marker.
---@param path string file or directory
---@param opts table|nil { patterns, stop, max_depth }
---@return string|nil
function M.root(path, opts)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  opts = opts or {}
  local config = require("projects.config").get()
  local patterns = opts.patterns or config.roots
  local stop = opts.stop and M.canonical(opts.stop) or nil
  local max_depth = opts.max_depth or 64

  local dir = start_dir(path)
  if dir == nil or dir == "" then
    return nil
  end

  local depth = 0
  while dir and dir ~= "" and depth <= max_depth do
    for _, pattern in ipairs(patterns) do
      if marker_present(dir, pattern) then
        return dir
      end
    end
    if stop and dir == stop then
      return nil
    end
    local parent = M.canonical(vim.fn.fnamemodify(dir, ":h"))
    if parent == dir then
      return nil
    end
    dir = parent
    depth = depth + 1
  end
  return nil
end

local function read_json(path)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  local ok, decoded = pcall(vim.json.decode, content)
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  return decoded
end

local function read_lines(path)
  local fd = io.open(path, "r")
  if not fd then
    return {}
  end
  local lines = {}
  for line in fd:lines() do
    lines[#lines + 1] = line
  end
  fd:close()
  return lines
end

local function expand(root, patterns, ignore)
  local dirs = {}
  for _, pattern in ipairs(patterns) do
    local matches = vim.fn.glob(root .. "/" .. pattern, false, true)
    for _, match in ipairs(matches) do
      if vim.fn.isdirectory(match) == 1 then
        local base = vim.fn.fnamemodify(match, ":t")
        if not (ignore and ignore[base]) then
          dirs[M.canonical(match)] = true
        end
      end
    end
  end
  return dirs
end

local function subproject(dir)
  local manifest = read_json(dir .. "/package.json")
  local name = manifest and manifest.name or vim.fn.fnamemodify(dir, ":t")
  return { name = name, path = M.canonical(dir) }
end

local function package_patterns(root, patterns)
  local manifest = read_json(root .. "/package.json")
  if not manifest then
    return patterns
  end
  local workspaces = manifest.workspaces
  if type(workspaces) == "table" and type(workspaces.packages) == "table" then
    workspaces = workspaces.packages
  end
  if type(workspaces) == "table" then
    for _, pattern in ipairs(workspaces) do
      if type(pattern) == "string" then
        patterns[#patterns + 1] = pattern
      end
    end
  end
  return patterns
end

local function pnpm_patterns(root, patterns)
  local lines = read_lines(root .. "/pnpm-workspace.yaml")
  local in_packages = false
  for _, line in ipairs(lines) do
    if line:match("^%s*packages%s*:") then
      in_packages = true
    elseif in_packages then
      local entry = line:match("^%s*%-%s*['\"]?([^'\"]+)['\"]?%s*$")
      if entry then
        patterns[#patterns + 1] = (entry:gsub("%s+$", ""))
      elseif line:match("^%S") then
        in_packages = false
      end
    end
  end
  return patterns
end

local function go_work_dirs(root)
  local lines = read_lines(root .. "/go.work")
  local dirs = {}
  local inside_block = false
  for _, line in ipairs(lines) do
    local trimmed = line:gsub("//.*$", "")
    if trimmed:match("^%s*use%s*%(") then
      inside_block = true
    elseif inside_block and trimmed:match("^%s*%)") then
      inside_block = false
    elseif inside_block then
      local entry = trimmed:match("^%s*([^%s]+)")
      if entry then
        dirs[#dirs + 1] = entry
      end
    else
      local single = trimmed:match("^%s*use%s+([^%s%(]+)")
      if single then
        dirs[#dirs + 1] = single
      end
    end
  end
  return dirs
end

local function cargo_members(root)
  local lines = read_lines(root .. "/Cargo.toml")
  local members, collecting = {}, false
  for _, line in ipairs(lines) do
    if not collecting then
      local inline = line:match("^%s*members%s*=%s*%[(.*)%]%s*$")
      if inline then
        for member in inline:gmatch('"([^"]+)"') do
          members[#members + 1] = member
        end
      elseif line:match("^%s*members%s*=%s*%[") then
        collecting = true
        for member in line:gmatch('"([^"]+)"') do
          members[#members + 1] = member
        end
      end
    else
      if line:match("%]") then
        collecting = false
      end
      for member in line:gmatch('"([^"]+)"') do
        members[#members + 1] = member
      end
    end
  end
  return members
end

---Subprojects declared by the monorepo manifests at `root`, sorted by name.
---@param root string
---@param opts table|nil { manifests }
---@return table[] { name, path }
function M.workspaces(root, opts)
  opts = opts or {}
  local config = require("projects.config").get()
  if config.workspaces and config.workspaces.enabled == false then
    return {}
  end
  root = M.canonical(root)
  local manifests = opts.manifests or (config.workspaces and config.workspaces.manifests) or {}
  local enabled = {}
  for _, manifest in ipairs(manifests) do
    enabled[manifest] = true
  end
  local ignore = { ["node_modules"] = true, ["target"] = true, ["dist"] = true, ["build"] = true }

  local patterns = {}
  local dirs = {}
  if enabled["package.json"] then
    patterns = package_patterns(root, patterns)
  end
  if enabled["pnpm-workspace.yaml"] then
    patterns = pnpm_patterns(root, patterns)
  end
  if #patterns > 0 then
    for dir in pairs(expand(root, patterns, ignore)) do
      dirs[dir] = true
    end
  end

  if enabled["go.work"] then
    for _, entry in ipairs(go_work_dirs(root)) do
      local dir = vim.fn.fnamemodify(root .. "/" .. entry, ":p")
      if vim.fn.isdirectory(dir) == 1 then
        dirs[M.canonical(dir)] = true
      end
    end
  end

  if enabled["Cargo.toml"] then
    for _, entry in ipairs(cargo_members(root)) do
      local dir = vim.fn.fnamemodify(root .. "/" .. entry, ":p")
      if vim.fn.isdirectory(dir) == 1 then
        dirs[M.canonical(dir)] = true
      end
    end
  end

  local result = {}
  for dir in pairs(dirs) do
    if dir ~= root then
      result[#result + 1] = subproject(dir)
    end
  end
  table.sort(result, function(a, b)
    if a.name == b.name then
      return a.path < b.path
    end
    return a.name < b.name
  end)
  return result
end

return M
