-- Hooks: the configured ones (S12) plus ones registered at runtime through the
-- public API, so another plugin can join the lifecycle without rewriting the
-- user's setup table.

local M = {}

local runtime = { on_enter = {}, on_leave = {} }
local NAMES = { on_enter = true, on_leave = true }

local function config()
  return require("projects.config").get()
end

local function assert_name(name)
  if not NAMES[name] then
    error(string.format("[projects] invalid hook %q: expected on_enter or on_leave", tostring(name)), 0)
  end
end

---Register a hook at runtime.
---@param name string on_enter|on_leave
---@param fn function
---@return function
function M.add(name, fn)
  assert_name(name)
  if type(fn) ~= "function" then
    error("[projects] a hook must be a function", 0)
  end
  runtime[name][#runtime[name] + 1] = fn
  return fn
end

---Every hook for `name`: configured first, then runtime ones.
---@param name string
---@return function[]
function M.list(name)
  assert_name(name)
  local result = {}
  for _, hook in ipairs(config().hooks[name] or {}) do
    result[#result + 1] = hook
  end
  for _, hook in ipairs(runtime[name]) do
    result[#result + 1] = hook
  end
  return result
end

---Run every hook for `name`. A failing hook is reported and never aborts the
---switch (S12).
---@param name string
---@param entry table
---@param ctx table
function M.run(name, entry, ctx)
  for _, hook in ipairs(M.list(name)) do
    local ok, err = pcall(hook, entry, ctx)
    if not ok then
      vim.notify(string.format("[projects] %s hook failed: %s", name, err), vim.log.levels.WARN)
    end
  end
end

---Drop the runtime hooks of one kind, or all of them.
---@param name string|nil
function M.clear(name)
  if name then
    assert_name(name)
    runtime[name] = {}
    return
  end
  runtime = { on_enter = {}, on_leave = {} }
end

return M
