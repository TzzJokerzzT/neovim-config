-- Statusline component (S20).
--
-- Cheap by design: it reads the project published by the last enter, never
-- walks the filesystem per redraw. lualine, heirline or a hand-written
-- `'statusline'` can call `require("projects").statusline()`.

local M = {}

local function config()
  return require("projects.config").get()
end

---Name of the project for `path`, without touching the disk.
---@param store table
---@param path string
---@return string
function M.name(store, path)
  local entry = store:get(path)
  if entry and entry.name then
    return entry.name
  end
  return vim.fn.fnamemodify(path, ":t")
end

---Statusline text for the current project, or an empty string.
---@param opts table|nil { store, path }
---@return string
function M.component(opts)
  opts = opts or {}
  local path = opts.path or vim.g.projects_current_path
  if type(path) ~= "string" or path == "" then
    return ""
  end
  local ok_store, store = pcall(function()
    return opts.store or require("projects.store").instance()
  end)
  if not ok_store or not store then
    return ""
  end
  local settings = config().statusline
  local text = (settings.format or "{icon} {name}")
    :gsub("{icon}", settings.icon or "")
    :gsub("{name}", M.name(store, path))
    :gsub("{path}", path)
  return vim.trim(text)
end

return M
