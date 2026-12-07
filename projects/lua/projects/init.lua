-- Public API (S23).
--
-- Everything another plugin or a keymap needs lives here and nowhere deeper:
-- `require("projects")` never returns nil, works before `setup()` (defaults
-- apply) and exposes no lifecycle internals.

local M = {}

local function config()
  return require("projects.config").get()
end

local function store()
  return require("projects.store").instance()
end

M.events = {
  enter = "ProjectsEnter",
  leave = "ProjectsLeave",
}

---Setup: merge options, install the opt-in autocmd and the session-on-exit
---hook. Never scans the disk and never detects a root (S22).
---@param opts table|nil
---@return table config
function M.setup(opts)
  local cfg = require("projects.config").setup(opts)
  require("projects.switch").setup_autocmds()

  local group = vim.api.nvim_create_augroup("ProjectsLifecycle", { clear = false })
  vim.api.nvim_clear_autocmds({ group = group })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if not require("projects.config").get().session.enabled then
        return
      end
      local current = vim.g.projects_current_path
      if type(current) ~= "string" or current == "" then
        return
      end
      pcall(require("projects.session").save, { path = current })
    end,
  })
  return cfg
end

---@return table
function M.config()
  return config()
end

---@return table
function M.design()
  return config().design
end

---Registered projects, pinned first then most recent.
---@param opts table|nil { tag, query }
---@return table[]
function M.list(opts)
  return require("projects.registry").list(opts)
end

---@param path string
---@return table|nil
function M.get(path)
  return require("projects.registry").get(path)
end

---@param input string|table
---@param opts table|nil
---@return table
function M.add(input, opts)
  return require("projects.registry").add(input, opts)
end

---@param input string|table
---@param opts table|nil
---@return boolean
function M.remove(input, opts)
  return require("projects.registry").remove(input, opts)
end

---Project owning the current cwd/buffer, if registered.
---@return table|nil
function M.current()
  return require("projects.switch").current()
end

---Enter a project (cwd scope, session, hooks, local config).
---@param entry string|table
---@param opts table|nil
---@return table
function M.open(entry, opts)
  return require("projects.switch").enter(entry, opts)
end

M.enter = M.open

---Run only the leave side for a project.
---@param entry string|table
---@param opts table|nil
function M.leave(entry, opts)
  return require("projects.switch").leave(entry, opts)
end

---Open the selector over the registry and enter the chosen project.
---@param opts table|nil { picker, tag, query, prompt }
---@return any
function M.select(opts)
  opts = opts or {}
  local entries = M.list({ tag = opts.tag, query = opts.query })
  if #entries == 0 then
    vim.notify("[projects] no projects yet: :ProjectAdd or :ProjectScan", vim.log.levels.WARN)
    return nil
  end
  local picker_opts = vim.tbl_extend("force", opts, {
    on_select = function(entry)
      M.open(entry)
    end,
  })
  return require("projects.picker").pick(entries, picker_opts)
end

---Detect the root of `path` with the configured markers.
---@param path string
---@param opts table|nil
---@return string|nil
function M.detect_root(path, opts)
  return require("projects.detect").root(path, opts)
end

---Subprojects declared by a monorepo root.
---@param root string
---@param opts table|nil
---@return table[]
function M.workspaces(root, opts)
  return require("projects.detect").workspaces(root, opts)
end

---Register every repository under `paths`.
---@param paths string[]
---@param opts table|nil
---@return table
function M.scan(paths, opts)
  return require("projects.scan").run(paths, opts)
end

---@param path string
---@param pinned boolean|nil
---@return table|nil
function M.pin(path, pinned)
  local s = store()
  local entry = s:set_pinned(path, pinned ~= false)
  require("projects.store").persist(s)
  return entry
end

---@param path string
---@return table|nil
function M.unpin(path)
  return M.pin(path, false)
end

---@param path string
---@param tag string
---@return table|nil
function M.tag(path, tag)
  local s = store()
  local entry = s:add_tag(path, tag)
  require("projects.store").persist(s)
  return entry
end

---@param path string
---@param tag string
---@return table|nil
function M.untag(path, tag)
  local s = store()
  local entry = s:remove_tag(path, tag)
  require("projects.store").persist(s)
  return entry
end

---Read (text == nil) or write the project notes.
---@param path string
---@param text string|nil
---@return string|table|nil
function M.notes(path, text)
  local s = store()
  if text == nil then
    local entry = s:get(path)
    return entry and entry.notes or nil
  end
  local entry = s:set_note(path, text)
  require("projects.store").persist(s)
  return entry
end

---List (text == nil) or append a todo.
---@param path string
---@param text string|nil
---@return table|nil
function M.todos(path)
  return M.todo(path)
end

function M.todo(path, text)
  local s = store()
  local entry = s:get(path)
  if not entry then
    return nil
  end
  if text == nil then
    return entry.todos or {}
  end
  local todo = s:add_todo(path, text)
  require("projects.store").persist(s)
  return todo
end

---Pinned files of a project: add, remove or list.
---@param action string
---@param path string
---@param file string|nil
---@return table|table[]|nil
function M.files(action, path, file)
  local s = store()
  local entry = s:get(path)
  if not entry then
    return nil
  end
  local result
  if action == "add" then
    result = s:add_file(path, file)
  elseif action == "remove" then
    result = s:remove_file(path, file)
  elseif action == "list" then
    return entry.files or {}
  else
    error(string.format("[projects] invalid files action %q: expected add, remove or list", tostring(action)), 0)
  end
  require("projects.store").persist(s)
  return result
end

---Statusline text for the current project ("" when there is none).
---@param opts table|nil
---@return string
function M.statusline(opts)
  return require("projects.statusline").component(opts)
end

---Re-read the registry from disk.
---@return table
function M.reload()
  return require("projects.registry").reload()
end

M.hooks = require("projects.hooks")
M.remote = require("projects.remote")
M.session = require("projects.session")
M.tasks = require("projects.tasks")
M.git = require("projects.git")
M.picker = require("projects.picker")
M.health = require("projects.health")
M.detect = require("projects.detect")
M.local_config = require("projects.local_config")

return M
