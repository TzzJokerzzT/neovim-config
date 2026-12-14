-- Reactive state store with pub-sub notifications for nvimdebug.

local config = require("nvimdebug.config")

local M = {}

local next_id = 0
local function gen_id(prefix)
  next_id = next_id + 1
  return string.format("%s_%d", prefix or "id", next_id)
end

---@return table
local function initial_state()
  return {
    sessions = {},
    session_order = {},
    active_session_id = nil,
    watches = {},
    breakpoints = {}, -- filepath -> list of { line, enabled, condition, hit_condition, log_message, verified, id }
    exception_filters = {
      { filter = "uncaught", label = "Uncaught Exceptions", enabled = false },
      { filter = "all", label = "All Exceptions", enabled = false },
    },
    console_entries = {},
    output_entries = {},
    accordion = {
      variables = true,
      watch = true,
      callstack = true,
      breakpoints = true,
    },
    active_drawer_tab = config.get().drawer.default_tab or "console",
    stopped_location = nil,
  }
end

M._state = initial_state()
M._subscribers = {}

---Return the raw state table (read-only by convention outside store mutators).
---@return table
function M.get()
  return M._state
end

---Subscribe a listener callback receiving `(topic, state)`. Returns an unsubscribe function.
---@param fn fun(topic: string, state: table)
---@return fun()
function M.subscribe(fn)
  local id = gen_id("sub")
  M._subscribers[id] = fn
  return function()
    M._subscribers[id] = nil
  end
end

---Notify all subscribers about a topic update.
---@param topic string
function M.notify(topic)
  for _, fn in pairs(M._subscribers) do
    pcall(fn, topic, M._state)
  end
end

---Ensure a session record exists in state and return it.
---@param session_id string|number
---@param meta? table
---@return table
function M.ensure_session(session_id, meta)
  local key = tostring(session_id)
  local s = M._state.sessions[key]
  if not s then
    s = {
      id = key,
      raw_id = session_id,
      name = (meta and meta.name) or ("Session " .. key),
      status = (meta and meta.status) or "running",
      config = (meta and meta.config) or {},
      threads = {},
      current_thread_id = nil,
      frames = {},
      current_frame_id = nil,
      scopes = {},
      vars_by_ref = {},
      prev_vars_by_ref = {},
      expanded_refs = {},
      compound_group = meta and meta.compound_group or nil,
      post_debug_task = meta and meta.post_debug_task or nil,
      workspace_root = meta and meta.workspace_root or nil,
    }
    M._state.sessions[key] = s
    table.insert(M._state.session_order, key)
    if not M._state.active_session_id then
      M._state.active_session_id = key
    end
  elseif meta then
    if meta.name then
      s.name = meta.name
    end
    if meta.status then
      s.status = meta.status
    end
    if meta.config then
      s.config = meta.config
    end
    if meta.compound_group ~= nil then
      s.compound_group = meta.compound_group
    end
    if meta.post_debug_task ~= nil then
      s.post_debug_task = meta.post_debug_task
    end
    if meta.workspace_root ~= nil then
      s.workspace_root = meta.workspace_root
    end
  end
  return s
end

---Return the active session table or nil.
---@return table|nil
function M.active_session()
  local id = M._state.active_session_id
  if not id then
    return nil
  end
  return M._state.sessions[id]
end

---Set active session by ID.
---@param session_id string|number
function M.set_active_session(session_id)
  local key = tostring(session_id)
  if M._state.sessions[key] then
    M._state.active_session_id = key
    local s = M._state.sessions[key]
    if s.status == "paused" and s.frames and s.frames[1] then
      local f = nil
      for _, frame in ipairs(s.frames) do
        if frame.id == s.current_frame_id then
          f = frame
          break
        end
      end
      f = f or s.frames[1]
      if f and f.source and f.source.path and f.line then
        M._state.stopped_location = { file = f.source.path, line = f.line, session_id = key }
      end
    end
    M.notify("session")
  end
end

---Remove or mark a session as stopped and advance active_session_id if needed.
---@param session_id string|number
function M.remove_session(session_id)
  local key = tostring(session_id)
  if not M._state.sessions[key] then
    return
  end
  M._state.sessions[key] = nil
  for i, id in ipairs(M._state.session_order) do
    if id == key then
      table.remove(M._state.session_order, i)
      break
    end
  end
  if M._state.stopped_location and M._state.stopped_location.session_id == key then
    M._state.stopped_location = nil
  end
  if M._state.active_session_id == key then
    M._state.active_session_id = M._state.session_order[1]
  end
  M.notify("session")
end

---Snapshot current variables before replacing them so changes can be highlighted.
---@param session_id string|number
function M.snapshot_variables(session_id)
  local s = M._state.sessions[tostring(session_id)]
  if not s then
    return
  end
  local snap = {}
  for ref, vars in pairs(s.vars_by_ref) do
    local by_name = {}
    for _, v in ipairs(vars) do
      by_name[v.name] = v.value
    end
    snap[ref] = by_name
  end
  s.prev_vars_by_ref = snap
end

---Toggle expanded state for a variable reference inside a session.
---@param session_id string|number
---@param ref number
---@return boolean
function M.toggle_var_expanded(session_id, ref)
  local s = M._state.sessions[tostring(session_id)]
  if not s or not ref or ref <= 0 then
    return false
  end
  local next_val = not s.expanded_refs[ref]
  s.expanded_refs[ref] = next_val
  M.notify("variables")
  return next_val
end

---Toggle an accordion section open/closed.
---@param section string
function M.toggle_section(section)
  if M._state.accordion[section] == nil then
    return
  end
  M._state.accordion[section] = not M._state.accordion[section]
  M.notify("accordion")
end

---Add a watch expression.
---@param expr string
---@return table
function M.add_watch(expr)
  local w = {
    id = gen_id("watch"),
    expr = expr,
    value = "<not evaluated>",
    type = nil,
    variables_ref = 0,
    error = nil,
    expanded = false,
  }
  table.insert(M._state.watches, w)
  M.notify("watch")
  return w
end

---Update a watch expression string by id.
---@param id string
---@param new_expr string
function M.update_watch_expr(id, new_expr)
  for _, w in ipairs(M._state.watches) do
    if w.id == id then
      w.expr = new_expr
      w.value = "<pending>"
      w.error = nil
      w.variables_ref = 0
      M.notify("watch")
      return
    end
  end
end

---Delete a watch by id.
---@param id string
function M.remove_watch(id)
  for i, w in ipairs(M._state.watches) do
    if w.id == id then
      table.remove(M._state.watches, i)
      M.notify("watch")
      return
    end
  end
end

---Upsert a breakpoint record for a file and line.
---@param filepath string
---@param line number
---@param opts? table
---@return table
function M.upsert_breakpoint(filepath, line, opts)
  opts = opts or {}
  local list = M._state.breakpoints[filepath]
  if not list then
    list = {}
    M._state.breakpoints[filepath] = list
  end
  for _, bp in ipairs(list) do
    if bp.line == line then
      if opts.enabled ~= nil then
        bp.enabled = opts.enabled
      end
      if opts.condition ~= nil then
        bp.condition = opts.condition ~= "" and opts.condition or nil
      end
      if opts.hit_condition ~= nil then
        bp.hit_condition = opts.hit_condition ~= "" and opts.hit_condition or nil
      end
      if opts.log_message ~= nil then
        bp.log_message = opts.log_message ~= "" and opts.log_message or nil
      end
      if opts.verified ~= nil then
        bp.verified = opts.verified
      end
      if opts.id ~= nil then
        bp.id = opts.id
      end
      M.notify("breakpoints")
      return bp
    end
  end
  local bp = {
    line = line,
    enabled = opts.enabled ~= false,
    condition = (opts.condition and opts.condition ~= "") and opts.condition or nil,
    hit_condition = (opts.hit_condition and opts.hit_condition ~= "") and opts.hit_condition or nil,
    log_message = (opts.log_message and opts.log_message ~= "") and opts.log_message or nil,
    verified = opts.verified ~= false,
    id = opts.id,
  }
  table.insert(list, bp)
  table.sort(list, function(a, b)
    return a.line < b.line
  end)
  M.notify("breakpoints")
  return bp
end

---Remove a breakpoint at file/line.
---@param filepath string
---@param line number
function M.remove_breakpoint(filepath, line)
  local list = M._state.breakpoints[filepath]
  if not list then
    return
  end
  for i, bp in ipairs(list) do
    if bp.line == line then
      table.remove(list, i)
      break
    end
  end
  if #list == 0 then
    M._state.breakpoints[filepath] = nil
  end
  M.notify("breakpoints")
end

---Find a breakpoint at file/line.
---@param filepath string
---@param line number
---@return table|nil
function M.find_breakpoint(filepath, line)
  local list = M._state.breakpoints[filepath]
  if not list then
    return nil
  end
  for _, bp in ipairs(list) do
    if bp.line == line then
      return bp
    end
  end
  return nil
end

---Clear all breakpoints.
function M.clear_breakpoints()
  M._state.breakpoints = {}
  M.notify("breakpoints")
end

---Toggle an exception filter by filter key.
---@param filter_key string
---@return boolean|nil
function M.toggle_exception_filter(filter_key)
  for _, ef in ipairs(M._state.exception_filters) do
    if ef.filter == filter_key then
      ef.enabled = not ef.enabled
      M.notify("breakpoints")
      return ef.enabled
    end
  end
  return nil
end

---Return list of enabled exception filter keys.
---@return string[]
function M.enabled_exception_filters()
  local out = {}
  for _, ef in ipairs(M._state.exception_filters) do
    if ef.enabled then
      table.insert(out, ef.filter)
    end
  end
  return out
end

---Append an entry to the console buffer (bounded).
---@param entry table
function M.append_console(entry)
  entry.id = entry.id or gen_id("con")
  entry.timestamp = entry.timestamp or os.date("%H:%M:%S")
  entry.expanded = entry.expanded or false
  local max_entries = config.get().drawer.max_entries or 500
  table.insert(M._state.console_entries, entry)
  while #M._state.console_entries > max_entries do
    table.remove(M._state.console_entries, 1)
  end
  M.notify("console")
end

---Append an entry to the output buffer (bounded).
---@param entry table
function M.append_output(entry)
  entry.id = entry.id or gen_id("out")
  entry.timestamp = entry.timestamp or os.date("%H:%M:%S")
  local max_entries = config.get().drawer.max_entries or 500
  table.insert(M._state.output_entries, entry)
  while #M._state.output_entries > max_entries do
    table.remove(M._state.output_entries, 1)
  end
  M.notify("output")
end

---Clear console or output entries.
---@param tab? string
function M.clear_drawer(tab)
  local target = tab or M._state.active_drawer_tab
  if target == "output" then
    M._state.output_entries = {}
    M.notify("output")
  else
    M._state.console_entries = {}
    M.notify("console")
  end
end

---Reset active runtime sessions while keeping user breakpoints/watches.
function M.reset_sessions()
  M._state.sessions = {}
  M._state.session_order = {}
  M._state.active_session_id = nil
  M._state.stopped_location = nil
  M.notify("session")
end

---Full reset (for testing).
function M.reset_all()
  M._state = initial_state()
  M.notify("reset")
end

return M
