-- One saved editing session per project.
--
-- Backed by `:mksession`, which is the only built-in way to restore buffers,
-- splits, tabpages and cursor positions together. A session is written when a
-- project is left and when Neovim exits, and replayed when the project is
-- entered again.

local M = {}

local function config()
  return require("projects.config").get()
end

local function project_path(entry)
  if type(entry) == "table" then
    return entry.path
  end
  return entry
end

---File that holds the session of `entry`.
---@param entry table|string
---@return string
function M.path(entry)
  local path = project_path(entry)
  local name = tostring(path):gsub("[^%w%-%._]", "%%")
  return string.format("%s/%s.vim", config().session_dir, name)
end

function M.exists(entry)
  return vim.fn.filereadable(M.path(entry)) == 1
end

---Save the current editing state for `entry`.
---@param entry table|string
---@return boolean
function M.save(entry)
  local cfg = config()
  if not cfg.session.enabled then
    return false
  end
  if vim.fn.isdirectory(cfg.session_dir) == 0 then
    vim.fn.mkdir(cfg.session_dir, "p")
  end
  local file = M.path(entry)
  local previous = vim.o.sessionoptions
  local ok = pcall(function()
    vim.o.sessionoptions = cfg.session.options
    vim.cmd("silent! mksession! " .. vim.fn.fnameescape(file))
  end)
  pcall(function()
    vim.o.sessionoptions = previous
  end)
  return ok and vim.fn.filereadable(file) == 1
end

---Replay the saved session of `entry`, if any.
---@param entry table|string
---@return boolean
function M.restore(entry)
  local cfg = config()
  if not cfg.session.enabled or not M.exists(entry) then
    return false
  end
  local file = M.path(entry)
  pcall(vim.cmd, "silent! source " .. vim.fn.fnameescape(file))
  return true
end

---@param entry table|string
---@return boolean
function M.delete(entry)
  if not M.exists(entry) then
    return false
  end
  return os.remove(M.path(entry)) ~= nil
end

return M
