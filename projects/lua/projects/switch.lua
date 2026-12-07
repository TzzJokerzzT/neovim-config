-- Entering and leaving projects.
--
-- Fixed order (S4): leave hooks and the outgoing session are handled first,
-- then the cwd moves, then the incoming session is replayed, then the enter
-- hooks run and the `User` events fire. Hooks never abort a switch: a broken
-- hook is reported and the switch continues.

local M = {}

local AUGROUP = "ProjectsAutoSwitch"

local function config()
  return require("projects.config").get()
end

---cwd command for a scope.
---@param scope string global|tab|window
---@return string
function M.scope_command(scope)
  local commands = { global = "cd", tab = "tcd", window = "lcd" }
  local command = commands[scope]
  if not command then
    error(string.format("[projects] invalid scope %q: expected global, tab or window", tostring(scope)), 0)
  end
  return command
end

local function run_hooks(name, entry, ctx)
  for _, hook in ipairs(config().hooks[name] or {}) do
    local ok, err = pcall(hook, entry, ctx)
    if not ok then
      vim.notify(string.format("[projects] %s hook failed: %s", name, err), vim.log.levels.WARN)
    end
  end
end

local function fire(event, entry)
  pcall(vim.api.nvim_exec_autocmds, "User", {
    pattern = event,
    data = { path = entry.path, name = entry.name },
  })
end

---Project that owns the current working directory.
---
---Three steps, so a manually registered project without root markers still
---counts: the exact cwd, then the nearest root marker, then the nearest
---registered ancestor (a tab or window cwd inside a project).
---@param store table|nil
---@return table|nil
function M.current(store)
  local detect = require("projects.detect")
  local s = store or require("projects.store").instance()
  local cwd = detect.canonical(vim.fn.getcwd())

  local exact = s:get(cwd)
  if exact then
    return exact
  end

  local root = detect.root(cwd)
  if root then
    return s:get(root) or { path = root, name = vim.fn.fnamemodify(root, ":t") }
  end

  local dir = cwd
  while dir do
    local found = s:get(dir)
    if found then
      return found
    end
    local parent = detect.canonical(vim.fn.fnamemodify(dir, ":h"))
    if parent == dir then
      break
    end
    dir = parent
  end
  return nil
end

local function is_remote(entry)
  return type(entry.remote) == "table" and type(entry.remote.host) == "string"
end

---Run the leave side for `entry`.
---@param entry table|string
---@param opts table|nil { store, save_session }
function M.leave(entry, opts)
  opts = opts or {}
  local cfg = config()
  if type(entry) == "string" then
    entry = { path = entry, name = vim.fn.fnamemodify(entry, ":t") }
  end
  run_hooks("on_leave", entry, { entry = entry, scope = cfg.scope })
  if cfg.session.enabled and opts.save_session ~= false then
    pcall(require("projects.session").save, entry)
  end
  fire("ProjectsLeave", entry)
end

---Enter `entry`: leave the previous project, move the cwd, restore, run hooks.
---@param entry table|string
---@param opts table|nil { store, previous, restore_session, save_session }
---@return table ctx
function M.enter(entry, opts)
  opts = opts or {}
  local cfg = config()
  local s = opts.store or require("projects.store").instance()

  if type(entry) == "string" then
    local found = s:get(entry)
    entry = found or s:upsert(entry)
  end
  if not entry.path then
    error("[projects] enter requires an entry with a path", 0)
  end

  local previous = opts.previous
  if previous == nil then
    previous = M.current(s)
  end
  if previous and previous.path == entry.path then
    previous = nil
  end

  local ctx = { entry = entry, previous = previous, scope = cfg.scope }

  if previous then
    M.leave(previous, { store = s, save_session = opts.save_session })
  end

  if is_remote(entry) then
    if not entry.remote.path then
      error("[projects] remote project needs a remote path", 0)
    end
    local ok, err = pcall(function()
      return require("projects.remote").enter(entry)
    end)
    if not ok then
      vim.notify(string.format("[projects] cannot enter %s: %s", entry.name or entry.path, err), vim.log.levels.ERROR)
      return ctx
    end
  elseif vim.fn.isdirectory(entry.path) == 0 then
    vim.notify(string.format("[projects] %s is not a directory", entry.path), vim.log.levels.ERROR)
    return ctx
  else
    vim.cmd(string.format("%s %s", M.scope_command(cfg.scope), vim.fn.fnameescape(entry.path)))
  end

  if cfg.session.enabled and opts.restore_session ~= false and not is_remote(entry) then
    pcall(require("projects.session").restore, entry)
  end

  local ok_local, local_config = pcall(require, "projects.local_config")
  if ok_local and not is_remote(entry) then
    pcall(local_config.apply, entry)
  end

  s:touch(entry.path)
  if opts.save ~= false then
    s:save()
  end

  vim.g.projects_current_path = entry.path
  run_hooks("on_enter", entry, ctx)
  fire("ProjectsEnter", entry)

  return ctx
end

---Install or remove the opt-in BufEnter autocmd (S13).
---@param opts table|nil { clear_only }
function M.setup_autocmds(opts)
  opts = opts or {}
  local group = vim.api.nvim_create_augroup(AUGROUP, { clear = true })
  if opts.clear_only or not config().auto_switch then
    return
  end
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function()
      local name = vim.api.nvim_buf_get_name(0)
      if name == "" or vim.bo.buftype ~= "" then
        return
      end
      local root = require("projects.detect").root(name)
      if not root or root == vim.g.projects_current_path then
        return
      end
      local s = require("projects.store").instance()
      local entry = s:get(root)
      if not entry then
        return
      end
      local previous = M.current(s)
      if previous and previous.path == root then
        return
      end
      pcall(M.enter, entry, { store = s, previous = previous, restore_session = false })
    end,
  })
end

return M
