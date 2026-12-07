-- One row per project, shared by the built-in window and every picker adapter.
--
-- The row is a display concern only: name, pin, current marker, tags, git
-- branch and open counter, in that order, with icons taken from the configured
-- design (S25).

local M = {}

local function config()
  return require("projects.config").get()
end

---Git decoration for a row: branch, dirty mark, ahead/behind.
---@param git table|nil
---@return string|nil
function M.git_text(git)
  if type(git) ~= "table" or type(git.branch) ~= "string" or git.branch == "" then
    return nil
  end
  local icons = config().design.icons
  local parts = { icons.git, git.branch }
  if git.dirty then
    parts[#parts + 1] = icons.dirty
  end
  if git.ahead and git.ahead > 0 then
    parts[#parts + 1] = string.format("^%d", git.ahead)
  end
  if git.behind and git.behind > 0 then
    parts[#parts + 1] = string.format("v%d", git.behind)
  end
  return table.concat(parts, " ")
end

---Resolve the git info for an entry, honouring the config switch. Never
---raises: a missing git or a broken repository only hides the decoration.
---@param entry table
---@return table|nil
function M.git_for(entry)
  local cfg = config()
  if not cfg.git.enabled or entry.remote then
    return nil
  end
  local ok, git = pcall(require, "projects.git")
  if not ok then
    return nil
  end
  local ok_info, info = pcall(git.info, entry.path)
  if not ok_info then
    return nil
  end
  return info
end

---@param entry table
---@param ctx table|nil { current, git, opens }
---@return string
function M.format(entry, ctx)
  ctx = ctx or {}
  local icons = config().design.icons
  local parts = { entry.pinned and icons.pinned or " " }
  if ctx.current then
    parts[#parts + 1] = icons.current
  end
  parts[#parts + 1] = entry.name or vim.fn.fnamemodify(entry.path or "", ":t")
  if entry.remote then
    parts[#parts + 1] = icons.remote
  end
  if type(entry.tags) == "table" and #entry.tags > 0 then
    parts[#parts + 1] = "[" .. table.concat(entry.tags, ",") .. "]"
  end
  local git = ctx.git
  if git == nil and ctx.resolve_git ~= false then
    git = M.git_for(entry)
  end
  local git_text = M.git_text(git)
  if git_text then
    parts[#parts + 1] = git_text
  end
  if ctx.opens ~= false and entry.opens and entry.opens > 0 then
    parts[#parts + 1] = string.format("(%d)", entry.opens)
  end
  return table.concat(parts, " ")
end

---Row with the cursor marker used by the built-in window.
---@param entry table
---@param ctx table|nil
---@param selected boolean
---@return string
function M.cursor_line(entry, ctx, selected)
  return (selected and "> " or "  ") .. M.format(entry, ctx)
end

return M
