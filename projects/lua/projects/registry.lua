-- Registry: the small set of operations the commands and the public API share.
--
-- Every mutation persists through the store, so a crash-free exit is never the
-- condition for a project to be remembered.

local M = {}

local function config()
  return require("projects.config").get()
end

local function store_from(opts)
  return (opts and opts.store) or require("projects.store").instance()
end

local function entry_path(input)
  if type(input) == "table" then
    return input.path
  end
  return input
end

---Root for `path`: the path itself when it is a root, the nearest ancestor
---otherwise. With `detect = false` the path is taken literally.
local function resolve_path(path, opts)
  local detect = require("projects.detect")
  local canonical = detect.canonical(vim.fn.expand(path))
  if opts.detect == false then
    return canonical
  end
  return detect.root(canonical) or canonical
end

---Register (or refresh) a project.
---@param input string|table path or { path, name, tags, remote }
---@param opts table|nil { store, detect, save, name }
---@return table entry
function M.add(input, opts)
  opts = opts or {}
  local store = store_from(opts)
  local provided = type(input) == "table" and input or { path = input }
  local path = provided.path or opts.path
  if type(path) ~= "string" or path == "" then
    error("[projects] add requires a path", 0)
  end
  local resolved = resolve_path(path, opts)
  local meta = {}
  for key, value in pairs(provided) do
    if key ~= "path" then
      meta[key] = value
    end
  end
  if opts.name then
    meta.name = opts.name
  end
  if not meta.name then
    local existing = store:get(resolved)
    meta.name = existing and existing.name or vim.fn.fnamemodify(resolved, ":t")
  end
  local entry = store:upsert(resolved, meta)
  if opts.save ~= false then
    require("projects.store").persist(store)
  end
  pcall(require("projects.ui.rows").prefetch, { entry })
  return entry
end

---Drop a project from the registry. The directory is never touched.
---@param input string|table
---@param opts table|nil { store, save }
---@return boolean
function M.remove(input, opts)
  opts = opts or {}
  local store = store_from(opts)
  local path = entry_path(input)
  if type(path) ~= "string" then
    return false
  end
  local removed = store:remove(require("projects.detect").canonical(path))
  if removed and opts.save ~= false then
    require("projects.store").persist(store)
  end
  return removed
end

---Registered entries, pinned first then most recent.
---@param opts table|nil { store, tag, query }
---@return table[]
function M.list(opts)
  return store_from(opts):all(opts)
end

---@param path string
---@param opts table|nil { store }
---@return table|nil
function M.get(path, opts)
  return store_from(opts):get(path)
end

---Project that owns the current buffer or cwd.
---@return table|nil
function M.current()
  return require("projects.switch").current()
end

---Add, remove and read pinned files (harpoon style).
---@param action string add|remove|list
---@param path string project root
---@param file string|nil
---@param opts table|nil
---@return table|table[]|nil
function M.files(action, path, file, opts)
  local store = store_from(opts)
  local result
  if action == "add" then
    result = store:add_file(path, file)
  elseif action == "remove" then
    result = store:remove_file(path, file)
  elseif action == "list" then
    local entry = store:get(path)
    result = entry and entry.files or {}
  else
    error(string.format("[projects] invalid files action %q: expected add, remove or list", tostring(action)), 0)
  end
  if opts and opts.save ~= false and action ~= "list" then
    require("projects.store").persist(store)
  end
  return result
end

---@param path string
---@param text string
---@param opts table|nil
function M.note(path, text, opts)
  local store = store_from(opts)
  local entry = store:get(path)
  if not entry then
    return nil
  end
  store:set_note(path, text)
  if not opts or opts.save ~= false then
    require("projects.store").persist(store)
  end
  return entry
end

---@param path string
---@param text string|nil nil lists the todos
---@param opts table|nil
function M.todo(path, text, opts)
  local store = store_from(opts)
  local entry = store:get(path)
  if not entry then
    return nil
  end
  local result = entry.todos or {}
  if text then
    result = store:add_todo(path, text)
  end
  if text and (not opts or opts.save ~= false) then
    require("projects.store").persist(store)
  end
  return result
end

---Re-read the store from disk (another Neovim instance may have written it).
function M.reload()
  local store = require("projects.store")
  store.reset()
  return store.instance()
end

M.config = config

return M
