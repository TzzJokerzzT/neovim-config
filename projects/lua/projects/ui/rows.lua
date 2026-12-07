-- One row per project, shared by the built-in window and every picker adapter.
--
-- Rendering is a pure read of the caches: `rows.format` never runs git or ssh,
-- so a redraw costs nothing. `rows.prefetch` warms those caches in the
-- background and calls back when a re-render makes sense (S16).

local M = {}

local function config()
  return require("projects.config").get()
end

local function separators()
  return config().design.separators or { cursor = "> ", blank = "  ", field = " " }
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
  return table.concat(parts, separators().field)
end

---Cached git info for an entry (local or remote). Never runs a process.
---@param entry table
---@return table|nil
function M.git_for(entry)
  local cfg = config()
  if not cfg.git.enabled then
    return nil
  end
  local ok_remote, remote = pcall(require, "projects.remote")
  if ok_remote and remote.is_remote(entry) then
    return remote.cached(entry)
  end
  local ok_git, git = pcall(require, "projects.git")
  if not ok_git then
    return nil
  end
  return git.cached(entry.path)
end

---Warm the git/ssh caches for `entries` in the background.
---Calls `done` synchronously when nothing is stale.
---@param entries table[]
---@param done function|nil
function M.prefetch(entries, done)
  done = done or function() end
  local paths, remotes = {}, {}
  local ok_remote, remote = pcall(require, "projects.remote")
  for _, entry in ipairs(entries or {}) do
    if ok_remote and remote.is_remote(entry) then
      remotes[#remotes + 1] = entry
    else
      paths[#paths + 1] = entry.path
    end
  end
  local pending = 2
  local function step()
    pending = pending - 1
    if pending == 0 then
      done()
    end
  end
  local ok_git, git = pcall(require, "projects.git")
  if ok_git then
    git.prefetch(paths, step)
  else
    step()
  end
  if ok_remote then
    remote.prefetch(remotes, step)
  else
    step()
  end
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
  return table.concat(parts, separators().field)
end

---Row with the cursor marker used by the built-in window.
---@param entry table
---@param ctx table|nil
---@param selected boolean
---@return string
function M.cursor_line(entry, ctx, selected)
  local marks = separators()
  return (selected and marks.cursor or marks.blank) .. M.format(entry, ctx)
end

return M
