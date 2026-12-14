-- Bridge between nvim-dap and nvimdebug's reactive state store.
-- Supports injecting a mock dap module for headless unit tests.

local adapters = require("nvimdebug.adapters")
local config = require("nvimdebug.config")
local persistence = require("nvimdebug.persistence")
local state = require("nvimdebug.state")

local M = {}

local dap_override = nil
local listeners_attached = false
local active_workspace = nil

local function get_dap()
  if dap_override then
    return dap_override
  end
  local ok, dap = pcall(require, "dap")
  if ok and dap then
    return dap
  end
  return nil
end

---Inject a mock dap module (used in headless tests).
---@param mock_dap table|nil
function M.set_dap_module(mock_dap)
  dap_override = mock_dap
  listeners_attached = false
end

---Return the currently tracked workspace root for persistence.
---@return string
function M.current_workspace()
  if active_workspace then
    return active_workspace
  end
  local ok, launch = pcall(require, "nvimdebug.launch")
  if ok then
    active_workspace = launch.find_workspace_root()
    return active_workspace
  end
  return (vim.uv or vim.loop).cwd() or vim.fn.getcwd()
end

local function persist_now()
  local ws = M.current_workspace()
  if ws then
    persistence.save(ws, state.get())
  end
end

local function parse_file_line(text)
  if type(text) ~= "string" then
    return nil, nil
  end
  local file, lnum = text:match("([%w%._/%-%\\]+%.[%a%d]+):(%d+)")
  if file and lnum then
    return file, tonumber(lnum)
  end
  return nil, nil
end

local function raw_session(session_id)
  local dap = get_dap()
  if not dap then
    return nil
  end
  local s = state.get().sessions[tostring(session_id)]
  if s and s._dap_session then
    return s._dap_session
  end
  if dap.session then
    local cur = dap.session()
    if cur and tostring(cur.id) == tostring(session_id) then
      return cur
    end
  end
  if dap.sessions then
    for _, sess in pairs(dap.sessions()) do
      if tostring(sess.id) == tostring(session_id) then
        return sess
      end
    end
  end
  return nil
end

local function dap_request(session, command, arguments, cb)
  if not session or not session.request then
    cb({ message = "DAP session does not support direct requests" }, nil)
    return
  end
  session:request(command, arguments, function(err, resp)
    vim.schedule(function()
      cb(err, resp)
    end)
  end)
end

---Evaluate all watch expressions against the active paused frame.
function M.refresh_watches()
  local s = state.active_session()
  if not s or s.status ~= "paused" then
    return
  end
  local watches = state.get().watches
  if #watches == 0 then
    return
  end
  local frame_id = s.current_frame_id
  for _, w in ipairs(watches) do
    M.evaluate(w.expr, "watch", function(err, resp)
      if err then
        w.error = err.message or tostring(err)
        w.value = "Error: " .. w.error
        w.variables_ref = 0
      elseif resp then
        w.error = nil
        w.value = resp.result or ""
        w.type = resp.type
        w.variables_ref = resp.variablesReference or 0
      end
      state.notify("watch")
    end, frame_id)
  end
end

---Fetch variables for a scope or expandable variable reference.
---@param session_id string|number
---@param variables_ref number
---@param cb? fun(vars: table[])
function M.fetch_variables(session_id, variables_ref, cb)
  local s = state.get().sessions[tostring(session_id)]
  local sess = raw_session(session_id)
  if not s or not sess or not variables_ref or variables_ref <= 0 then
    if cb then
      cb({})
    end
    return
  end
  dap_request(sess, "variables", { variablesReference = variables_ref }, function(err, resp)
    if not err and resp and type(resp.variables) == "table" then
      s.vars_by_ref[variables_ref] = resp.variables
      state.notify("variables")
      if cb then
        cb(resp.variables)
      end
    elseif cb then
      cb({})
    end
  end)
end

---Fetch scopes and top-level variables for a frame.
---@param session_id string|number
---@param frame_id number
function M.select_frame(session_id, frame_id)
  local s = state.get().sessions[tostring(session_id)]
  local sess = raw_session(session_id)
  if not s or not sess then
    return
  end
  s.current_frame_id = frame_id
  for _, f in ipairs(s.frames) do
    if f.id == frame_id and f.source and f.source.path and f.line then
      state.get().stopped_location = { file = f.source.path, line = f.line, session_id = s.id }
      break
    end
  end
  state.snapshot_variables(s.id)
  dap_request(sess, "scopes", { frameId = frame_id }, function(err, resp)
    if err or not resp or type(resp.scopes) ~= "table" then
      state.notify("callstack")
      return
    end
    s.scopes = resp.scopes
    local pending = #resp.scopes
    if pending == 0 then
      state.notify("variables")
      M.refresh_watches()
      return
    end
    for _, sc in ipairs(resp.scopes) do
      if sc.variablesReference and sc.variablesReference > 0 then
        M.fetch_variables(s.id, sc.variablesReference, function()
          pending = pending - 1
          if pending == 0 then
            state.notify("variables")
            M.refresh_watches()
          end
        end)
      else
        pending = pending - 1
        if pending == 0 then
          state.notify("variables")
          M.refresh_watches()
        end
      end
    end
  end)
end

local function refresh_stopped_session(session, event_body)
  local s = state.ensure_session(session.id, {
    name = (session.config and session.config.name) or "Debug",
    status = "paused",
    config = session.config,
  })
  s._dap_session = session
  s.status = "paused"
  state.get().active_session_id = s.id

  local thread_id = event_body and event_body.threadId or s.current_thread_id or 1
  s.current_thread_id = thread_id

  dap_request(session, "threads", {}, function(t_err, t_resp)
    if not t_err and t_resp and type(t_resp.threads) == "table" then
      s.threads = t_resp.threads
    end
    dap_request(session, "stackTrace", { threadId = thread_id, startFrame = 0, levels = 30 }, function(st_err, st_resp)
      if not st_err and st_resp and type(st_resp.stackFrames) == "table" then
        s.frames = st_resp.stackFrames
        local top = st_resp.stackFrames[1]
        if top then
          s.current_frame_id = top.id
          if top.source and top.source.path and top.line then
            state.get().stopped_location = { file = top.source.path, line = top.line, session_id = s.id }
          end
          M.select_frame(s.id, top.id)
        end
      end
      state.notify("callstack")
      state.notify("session")
    end)
  end)
end

---Attach nvim-dap event listeners once.
function M.attach_listeners()
  if listeners_attached then
    return true
  end
  local dap = get_dap()
  if not dap or not dap.listeners then
    return false
  end

  local key = "nvimdebug"

  dap.listeners.after.event_initialized[key] = function(session)
    local s = state.ensure_session(session.id, {
      name = (session.config and session.config.name) or "Debug",
      status = "running",
      config = session.config,
    })
    s._dap_session = session
    if session.capabilities and type(session.capabilities.exceptionBreakpointFilters) == "table" then
      local existing = {}
      for _, ef in ipairs(state.get().exception_filters) do
        existing[ef.filter] = ef.enabled
      end
      local updated = {}
      for _, f in ipairs(session.capabilities.exceptionBreakpointFilters) do
        table.insert(updated, {
          filter = f.filter,
          label = f.label or f.filter,
          enabled = existing[f.filter] ~= nil and existing[f.filter] or (f.default == true),
        })
      end
      if #updated > 0 then
        state.get().exception_filters = updated
      end
    end
    M.apply_exception_filters(session)
    state.notify("session")
    if config.get().auto_open then
      pcall(function()
        require("nvimdebug.ui").open_on_debug()
      end)
    end
  end

  dap.listeners.after.event_stopped[key] = function(session, body)
    refresh_stopped_session(session, body)
    if config.get().auto_open then
      pcall(function()
        require("nvimdebug.ui").open_on_debug()
      end)
    end
  end

  dap.listeners.after.event_continued[key] = function(session)
    local s = state.get().sessions[tostring(session.id)]
    if s then
      s.status = "running"
    end
    if state.get().stopped_location and state.get().stopped_location.session_id == tostring(session.id) then
      state.get().stopped_location = nil
    end
    state.notify("session")
  end

  local function handle_end(session)
    local s = state.get().sessions[tostring(session.id)]
    local compound_group = s and s.compound_group or nil
    local post_task = s and s.post_debug_task or nil
    local ws = s and s.workspace_root or M.current_workspace()

    state.remove_session(session.id)

    if compound_group then
      for id, other in pairs(state.get().sessions) do
        if other.compound_group == compound_group then
          if other._dap_session and other._dap_session.close then
            pcall(function()
              other._dap_session:close()
            end)
          end
          state.remove_session(id)
        end
      end
    end

    if post_task and post_task ~= "" then
      local ok_l, launch = pcall(require, "nvimdebug.launch")
      if ok_l then
        launch.run_task(post_task, ws, function() end)
      end
    end

    if config.get().auto_close and #state.get().session_order == 0 then
      pcall(function()
        require("nvimdebug.ui").close_all()
      end)
    end
  end

  dap.listeners.after.event_terminated[key] = handle_end
  dap.listeners.after.event_exited[key] = handle_end

  dap.listeners.after.event_output[key] = function(_, body)
    if not body or not body.output then
      return
    end
    local cat = body.category or "console"
    local file, lnum = parse_file_line(body.output)
    if body.source and body.source.path then
      file = body.source.path
      lnum = body.line or lnum
    end
    local text = body.output:gsub("\r?\n$", "")
    if text == "" then
      return
    end
    state.append_output({
      category = cat,
      text = text,
      file = file,
      line = lnum,
    })
    if cat == "console" or cat == "stderr" or cat == "stdout" then
      state.append_console({
        kind = cat == "stderr" and "error" or "output",
        text = text,
        variables_ref = body.variablesReference or 0,
        file = file,
        line = lnum,
      })
    end
  end

  dap.listeners.after.event_breakpoint[key] = function(_, body)
    if not body or not body.breakpoint then
      return
    end
    local bp = body.breakpoint
    if bp.source and bp.source.path and bp.line then
      local existing = state.find_breakpoint(bp.source.path, bp.line)
      if existing then
        existing.verified = bp.verified ~= false
        existing.id = bp.id
        state.notify("breakpoints")
      end
    end
  end

  listeners_attached = true
  return true
end

---Initialize adapters, listeners, and restore persisted state for current workspace.
function M.init()
  local dap = get_dap()
  if dap then
    adapters.register(dap)
    M.attach_listeners()
  end
  local ws = M.current_workspace()
  persistence.apply(ws, state, M)
end

---Start a DAP configuration through nvim-dap.
---@param cfg table
---@param meta? table
function M.run(cfg, meta)
  local dap = get_dap()
  if not dap then
    vim.notify("nvim-dap is not available", vim.log.levels.ERROR)
    return
  end
  adapters.register(dap)
  M.attach_listeners()

  -- Hook metadata when next session initializes
  if meta and (meta.compound_group or meta.post_debug_task or meta.workspace_root) then
    local hook_key = "nvimdebug_run_meta"
    dap.listeners.before.event_initialized[hook_key] = function(session)
      dap.listeners.before.event_initialized[hook_key] = nil
      state.ensure_session(session.id, {
        name = (session.config and session.config.name) or cfg.name,
        config = session.config or cfg,
        compound_group = meta.compound_group,
        post_debug_task = meta.post_debug_task,
        workspace_root = meta.workspace_root,
      })
    end
  end

  dap.run(cfg)
end

---Sync a single breakpoint from our store into nvim-dap's breakpoint registry.
---@param filepath string
---@param bp table
function M.sync_breakpoint_to_dap(filepath, bp)
  local dap = get_dap()
  if not dap then
    return
  end
  local ok_bp, dap_bps = pcall(require, "dap.breakpoints")
  local bufnr = vim.fn.bufnr(filepath)
  if ok_bp and dap_bps and bufnr ~= -1 then
    dap_bps.remove(bufnr, bp.line)
    if bp.enabled then
      dap_bps.set({
        condition = bp.condition,
        hit_condition = bp.hit_condition,
        log_message = bp.log_message,
      }, bufnr, bp.line)
    end
  end
end

---Toggle a breakpoint at file/line (or current cursor position).
---@param filepath? string
---@param line? number
function M.toggle_breakpoint(filepath, line)
  filepath = filepath or vim.api.nvim_buf_get_name(0)
  line = line or vim.api.nvim_win_get_cursor(0)[1]
  if filepath == "" then
    return
  end
  local existing = state.find_breakpoint(filepath, line)
  if existing then
    state.remove_breakpoint(filepath, line)
    local dap = get_dap()
    if dap then
      local ok_bp, dap_bps = pcall(require, "dap.breakpoints")
      local bufnr = vim.fn.bufnr(filepath)
      if ok_bp and dap_bps and bufnr ~= -1 then
        dap_bps.remove(bufnr, line)
      end
    end
  else
    local bp = state.upsert_breakpoint(filepath, line, { enabled = true })
    M.sync_breakpoint_to_dap(filepath, bp)
  end
  persist_now()
end

---Toggle enabled/disabled state of a breakpoint without deleting it from store.
---@param filepath? string
---@param line? number
function M.toggle_breakpoint_enabled(filepath, line)
  filepath = filepath or vim.api.nvim_buf_get_name(0)
  line = line or vim.api.nvim_win_get_cursor(0)[1]
  if filepath == "" then
    return
  end
  local existing = state.find_breakpoint(filepath, line)
  if not existing then
    local bp = state.upsert_breakpoint(filepath, line, { enabled = true })
    M.sync_breakpoint_to_dap(filepath, bp)
  else
    existing.enabled = not existing.enabled
    state.notify("breakpoints")
    M.sync_breakpoint_to_dap(filepath, existing)
  end
  persist_now()
end

---Set or update a conditional breakpoint.
---@param filepath? string
---@param line? number
---@param condition? string
function M.set_conditional_breakpoint(filepath, line, condition)
  filepath = filepath or vim.api.nvim_buf_get_name(0)
  line = line or vim.api.nvim_win_get_cursor(0)[1]
  if filepath == "" then
    return
  end
  local apply = function(cond)
    if cond == nil then
      return
    end
    local bp = state.upsert_breakpoint(filepath, line, { enabled = true, condition = cond })
    M.sync_breakpoint_to_dap(filepath, bp)
    persist_now()
  end
  if condition ~= nil then
    apply(condition)
  else
    local existing = state.find_breakpoint(filepath, line)
    vim.ui.input({ prompt = "Breakpoint condition: ", default = existing and existing.condition or "" }, apply)
  end
end

---Set or update a logpoint.
---@param filepath? string
---@param line? number
---@param message? string
function M.set_logpoint(filepath, line, message)
  filepath = filepath or vim.api.nvim_buf_get_name(0)
  line = line or vim.api.nvim_win_get_cursor(0)[1]
  if filepath == "" then
    return
  end
  local apply = function(msg)
    if msg == nil then
      return
    end
    local bp = state.upsert_breakpoint(filepath, line, { enabled = true, log_message = msg })
    M.sync_breakpoint_to_dap(filepath, bp)
    persist_now()
  end
  if message ~= nil then
    apply(message)
  else
    local existing = state.find_breakpoint(filepath, line)
    vim.ui.input({ prompt = "Logpoint message (use {expr}): ", default = existing and existing.log_message or "" }, apply)
  end
end

---Clear all breakpoints from store and nvim-dap.
function M.clear_breakpoints()
  state.clear_breakpoints()
  local dap = get_dap()
  if dap and dap.clear_breakpoints then
    dap.clear_breakpoints()
  end
  persist_now()
end

---Send current exception filters to an active session or nvim-dap.
---@param session? table
function M.apply_exception_filters(session)
  local filters = state.enabled_exception_filters()
  local dap = get_dap()
  if session and session.request then
    session:request("setExceptionBreakpoints", { filters = filters }, function() end)
  elseif dap and dap.set_exception_breakpoints then
    dap.set_exception_breakpoints(filters)
  end
end

---Toggle an exception filter and sync to active sessions.
---@param filter_key string
function M.toggle_exception_filter(filter_key)
  state.toggle_exception_filter(filter_key)
  for _, s in pairs(state.get().sessions) do
    if s._dap_session then
      M.apply_exception_filters(s._dap_session)
    end
  end
  persist_now()
end

---Continue active session, or launch configuration picker if no session is active.
function M.continue_or_start()
  local dap = get_dap()
  local active = state.active_session()
  if active and active.status == "paused" and dap then
    dap.continue()
    return
  end
  if active and active.status == "running" and dap and dap.pause then
    dap.pause()
    return
  end
  require("nvimdebug.launch").pick_and_run()
end

function M.step_over()
  local dap = get_dap()
  if dap and dap.step_over then
    dap.step_over()
  end
end

function M.step_into()
  local dap = get_dap()
  if dap and dap.step_into then
    dap.step_into()
  end
end

function M.step_out()
  local dap = get_dap()
  if dap and dap.step_out then
    dap.step_out()
  end
end

function M.restart()
  local dap = get_dap()
  if dap and dap.restart then
    dap.restart()
  end
end

---@param all? boolean
function M.terminate(all)
  local dap = get_dap()
  if all then
    for id, s in pairs(state.get().sessions) do
      if s._dap_session and s._dap_session.close then
        pcall(function()
          s._dap_session:close()
        end)
      end
      state.remove_session(id)
    end
    if dap and dap.terminate then
      pcall(dap.terminate)
    end
    return
  end
  if dap and dap.terminate then
    dap.terminate()
  end
  local active = state.active_session()
  if active then
    state.remove_session(active.id)
  end
end

---Evaluate an expression in the active session/frame.
---@param expr string
---@param context? string ("watch"|"hover"|"repl")
---@param cb fun(err: table|nil, resp: table|nil)
---@param frame_id? number
function M.evaluate(expr, context, cb, frame_id)
  local s = state.active_session()
  local sess = s and raw_session(s.id) or nil
  if not sess then
    cb({ message = "No active debug session" }, nil)
    return
  end
  dap_request(sess, "evaluate", {
    expression = expr,
    frameId = frame_id or s.current_frame_id,
    context = context or "repl",
  }, cb)
end

---Update a variable's value via DAP setVariable.
---@param session_id string|number
---@param container_ref number
---@param name string
---@param value string
---@param cb? fun(err: table|nil, resp: table|nil)
function M.set_variable(session_id, container_ref, name, value, cb)
  local sess = raw_session(session_id)
  if not sess then
    if cb then
      cb({ message = "No active session" }, nil)
    end
    return
  end
  dap_request(sess, "setVariable", {
    variablesReference = container_ref,
    name = name,
    value = value,
  }, function(err, resp)
    if not err then
      M.fetch_variables(session_id, container_ref)
      M.refresh_watches()
    end
    if cb then
      cb(err, resp)
    end
  end)
end

return M
