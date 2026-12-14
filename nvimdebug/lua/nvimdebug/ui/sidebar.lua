-- Unified single-buffer VS Code-like Run & Debug sidebar with collapsible
-- accordion sections: VARIABLES, WATCH, CALL STACK, BREAKPOINTS.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_sidebar")
local buf = nil
local win = nil
local last_meta = {}

local SECTION_TITLES = {
  variables = "VARIABLES",
  watch = "WATCH",
  callstack = "CALL STACK",
  breakpoints = "BREAKPOINTS",
}

local function one_line(s)
  return (tostring(s or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
end

local function add_line(lines, hls, meta_list, text, hl_spans, meta)
  local row = #lines -- 0-based index for next line
  lines[#lines + 1] = one_line(text)
  meta_list[#meta_list + 1] = meta or {}
  for _, sp in ipairs(hl_spans or {}) do
    hls[#hls + 1] = { row = row, col_start = sp[1], col_end = sp[2], group = sp[3] }
  end
end

local function append_var_nodes(lines, hls, meta_list, session, container_ref, depth, ic)
  local vars = session.vars_by_ref[container_ref] or {}
  local prev = session.prev_vars_by_ref[container_ref] or {}
  local indent = string.rep("  ", depth)

  for _, v in ipairs(vars) do
    local ref = v.variablesReference or 0
    local expandable = ref > 0
    local expanded = expandable and session.expanded_refs[ref] == true
    local prefix = expandable and (expanded and ic.expanded .. " " or ic.collapsed .. " ") or "  "
    local name = one_line(v.name)
    local val = one_line(v.value)
    local vtype = v.type and (" : " .. one_line(v.type)) or ""
    local changed = prev[v.name] ~= nil and prev[v.name] ~= tostring(v.value or "")

    local line = string.format("%s%s%s = %s%s", indent, prefix, name, val, vtype)
    local name_start = #indent + #prefix
    local name_end = name_start + #name
    local val_start = name_end + 3
    local val_end = val_start + #val
    local spans = {
      { name_start, name_end, "NvimDebugVarName" },
      { val_start, val_end, changed and "NvimDebugVarChanged" or "NvimDebugVarValue" },
    }
    if vtype ~= "" then
      table.insert(spans, { val_end, val_end + #vtype, "NvimDebugVarType" })
    end

    add_line(lines, hls, meta_list, line, spans, {
      kind = "variable",
      session_id = session.id,
      container_ref = container_ref,
      var = v,
    })

    if expanded then
      append_var_nodes(lines, hls, meta_list, session, ref, depth + 1, ic)
    end
  end
end

---Build pure render lines, highlight spans, and per-line metadata for the sidebar.
---@param st? table
---@return { lines: string[], highlights: table[], line_meta: table[] }
function M.build_lines(st)
  st = st or state.get()
  local cfg = config.get()
  local ic = cfg.icons
  local lines = {}
  local hls = {}
  local meta_list = {}

  local active = st.active_session_id and st.sessions[st.active_session_id] or nil
  local status_label = active and active.status or "idle"
  local header_text = active and string.format("RUN & DEBUG — %s (%s)", active.name, status_label)
    or "RUN & DEBUG — idle"
  add_line(lines, hls, meta_list, header_text, { { 0, #header_text, "NvimDebugSectionHeader" } }, { kind = "title" })
  add_line(lines, hls, meta_list, string.rep("─", math.max(24, cfg.sidebar.width - 2)), {}, { kind = "sep" })

  for _, sec in ipairs(cfg.sidebar.sections) do
    local is_open = st.accordion[sec] ~= false
    local arrow = is_open and ic.expanded or ic.collapsed
    local title = string.format("%s %s", arrow, SECTION_TITLES[sec] or sec:upper())
    add_line(lines, hls, meta_list, title, {
      { 0, #arrow, "NvimDebugSectionIcon" },
      { #arrow + 1, #title, "NvimDebugSectionHeader" },
    }, { kind = "section", section = sec })

    if is_open then
      if sec == "variables" then
        if not active then
          add_line(lines, hls, meta_list, "  (no active session)", { { 2, 21, "Comment" } }, { kind = "empty" })
        elseif #active.scopes == 0 then
          add_line(lines, hls, meta_list, "  (not paused)", { { 2, 14, "Comment" } }, { kind = "empty" })
        else
          for _, sc in ipairs(active.scopes) do
            local sref = sc.variablesReference or 0
            local s_open = active.expanded_refs[sref] ~= false -- Scopes default expanded
            if active.expanded_refs[sref] == nil and sref > 0 then
              active.expanded_refs[sref] = true
            end
            local sc_arrow = s_open and ic.expanded or ic.collapsed
            local sc_line = string.format("  %s %s", sc_arrow, sc.name or "Scope")
            add_line(lines, hls, meta_list, sc_line, { { 2, #sc_line, "NvimDebugScopeTitle" } }, {
              kind = "scope",
              session_id = active.id,
              variables_ref = sref,
            })
            if s_open and sref > 0 then
              append_var_nodes(lines, hls, meta_list, active, sref, 2, ic)
            end
          end
        end
      elseif sec == "watch" then
        if #st.watches == 0 then
          add_line(
            lines,
            hls,
            meta_list,
            "  (empty — press 'a' to add)",
            { { 2, 29, "Comment" } },
            { kind = "empty", section = "watch" }
          )
        else
          for _, w in ipairs(st.watches) do
            local ref = w.variables_ref or 0
            local expandable = ref > 0
            local expanded = expandable and w.expanded
            local prefix = expandable and (expanded and ic.expanded .. " " or ic.collapsed .. " ") or "  "
            local wexpr = one_line(w.expr)
            local wval = one_line(w.value)
            local line = string.format("  %s%s = %s", prefix, wexpr, wval)
            local es = 2 + #prefix
            local ee = es + #wexpr
            local val_hl = w.error and "NvimDebugWatchError" or "NvimDebugVarValue"
            add_line(lines, hls, meta_list, line, {
              { es, ee, "NvimDebugVarName" },
              { ee + 3, #line, val_hl },
            }, { kind = "watch", watch = w, session_id = active and active.id or nil })
            if expanded and active then
              append_var_nodes(lines, hls, meta_list, active, ref, 3, ic)
            end
          end
        end
      elseif sec == "callstack" then
        if #st.session_order == 0 then
          add_line(lines, hls, meta_list, "  (no running sessions)", { { 2, 22, "Comment" } }, { kind = "empty" })
        else
          for _, sid in ipairs(st.session_order) do
            local sess = st.sessions[sid]
            local is_active = sid == st.active_session_id
            local mark = is_active and "●" or "○"
            local s_line = string.format("  %s %s [%s]", mark, sess.name, sess.status)
            local s_hl = sess.status == "paused" and "NvimDebugStatusPaused"
              or (sess.status == "running" and "NvimDebugStatusRunning" or "NvimDebugStatusStopped")
            add_line(lines, hls, meta_list, s_line, { { 2, #s_line, s_hl } }, {
              kind = "session",
              session_id = sid,
            })
            for _, f in ipairs(sess.frames or {}) do
              local fname = one_line(f.name or "<anonymous>")
              local src = one_line(f.source and (f.source.name or vim.fn.fnamemodify(f.source.path or "", ":t")) or "?")
              local loc = string.format("%s:%s", src, tostring(f.line or "?"))
              local is_cur_frame = is_active and sess.current_frame_id == f.id
              local fmark = is_cur_frame and "▶ " or "  "
              local f_line = string.format("    %s%s  %s", fmark, fname, loc)
              local name_start = 4 + #fmark
              local name_end = name_start + #fname
              add_line(lines, hls, meta_list, f_line, {
                { name_start, name_end, is_cur_frame and "NvimDebugFrameActive" or "NvimDebugFrameInactive" },
                { name_end + 2, #f_line, "NvimDebugFramePath" },
              }, {
                kind = "frame",
                session_id = sid,
                frame = f,
              })
            end
          end
        end
      elseif sec == "breakpoints" then
        for _, ef in ipairs(st.exception_filters or {}) do
          local box = ef.enabled and ic.checked or ic.unchecked
          local ef_line = string.format("  %s %s", box, ef.label or ef.filter)
          add_line(lines, hls, meta_list, ef_line, {
            { 2, 2 + #box, ef.enabled and "NvimDebugBpEnabled" or "NvimDebugBpDisabled" },
          }, { kind = "exception_filter", filter = ef.filter })
        end

        local files = vim.tbl_keys(st.breakpoints or {})
        table.sort(files)
        for _, filepath in ipairs(files) do
          local rel = vim.fn.fnamemodify(filepath, ":.")
          for _, bp in ipairs(st.breakpoints[filepath] or {}) do
            local box = bp.enabled and ic.checked or ic.unchecked
            local badge = ""
            local badge_hl = bp.enabled and "NvimDebugBpEnabled" or "NvimDebugBpDisabled"
            if bp.log_message then
              badge = string.format(" [log: %s]", one_line(bp.log_message))
              badge_hl = "NvimDebugBpLogpoint"
            elseif bp.condition then
              badge = string.format(" [if: %s]", one_line(bp.condition))
              badge_hl = "NvimDebugBpCondition"
            end
            local bp_line = string.format("  %s %s:%d%s", box, rel, bp.line, badge)
            local spans = {
              { 2, 2 + #box, bp.enabled and "NvimDebugBpEnabled" or "NvimDebugBpDisabled" },
            }
            if badge ~= "" then
              table.insert(spans, { #bp_line - #badge, #bp_line, badge_hl })
            end
            add_line(lines, hls, meta_list, bp_line, spans, {
              kind = "breakpoint",
              filepath = filepath,
              bp = bp,
            })
          end
        end
      end
    end
  end

  return { lines = lines, highlights = hls, line_meta = meta_list }
end

local function jump_to_location(filepath, line)
  if not filepath or filepath == "" or not line then
    return
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].buftype == "" then
      vim.api.nvim_set_current_win(w)
      vim.cmd("edit " .. vim.fn.fnameescape(filepath))
      pcall(vim.api.nvim_win_set_cursor, w, { line, 0 })
      return
    end
  end
end

local function current_meta()
  if not win or not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(win)[1]
  return last_meta[row]
end

local function handle_activate()
  local m = current_meta()
  if not m then
    return
  end
  local bridge = require("nvimdebug.dap_bridge")
  if m.kind == "section" then
    state.toggle_section(m.section)
  elseif m.kind == "scope" then
    state.toggle_var_expanded(m.session_id, m.variables_ref)
  elseif m.kind == "variable" then
    local ref = m.var and m.var.variablesReference or 0
    if ref > 0 then
      local expanded = state.toggle_var_expanded(m.session_id, ref)
      if expanded then
        bridge.fetch_variables(m.session_id, ref)
      end
    end
  elseif m.kind == "watch" then
    local w = m.watch
    if w and w.variables_ref and w.variables_ref > 0 and m.session_id then
      w.expanded = not w.expanded
      if w.expanded then
        bridge.fetch_variables(m.session_id, w.variables_ref)
      else
        state.notify("watch")
      end
    end
  elseif m.kind == "session" then
    state.set_active_session(m.session_id)
  elseif m.kind == "frame" then
    bridge.select_frame(m.session_id, m.frame.id)
    if m.frame.source and m.frame.source.path and m.frame.line then
      jump_to_location(m.frame.source.path, m.frame.line)
    end
  elseif m.kind == "exception_filter" then
    bridge.toggle_exception_filter(m.filter)
  elseif m.kind == "breakpoint" then
    jump_to_location(m.filepath, m.bp.line)
  end
end

local function setup_keymaps(b)
  local map = function(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = b, silent = true, nowait = true, desc = desc })
  end

  map("<CR>", handle_activate, "Activate or toggle")
  map("za", handle_activate, "Toggle section")
  map("l", handle_activate, "Expand")
  map("<LeftMouse>", function()
    local pos = vim.fn.getmousepos()
    if pos.winid == win and pos.line > 0 then
      vim.api.nvim_win_set_cursor(win, { pos.line, 0 })
      handle_activate()
    end
  end, "Click item")

  map("h", function()
    local m = current_meta()
    if not m then
      return
    end
    if m.kind == "variable" and m.var and (m.var.variablesReference or 0) > 0 then
      local s = state.get().sessions[m.session_id]
      if s and s.expanded_refs[m.var.variablesReference] then
        s.expanded_refs[m.var.variablesReference] = false
        state.notify("variables")
      end
    elseif m.kind == "section" and state.get().accordion[m.section] then
      state.toggle_section(m.section)
    end
  end, "Collapse")

  map("a", function()
    vim.ui.input({ prompt = "Watch expression: " }, function(expr)
      if expr and expr ~= "" then
        state.add_watch(expr)
        require("nvimdebug.dap_bridge").refresh_watches()
      end
    end)
  end, "Add watch")

  map("e", function()
    local m = current_meta()
    if not m then
      return
    end
    if m.kind == "watch" then
      vim.ui.input({ prompt = "Edit watch: ", default = m.watch.expr }, function(expr)
        if expr and expr ~= "" then
          state.update_watch_expr(m.watch.id, expr)
          require("nvimdebug.dap_bridge").refresh_watches()
        end
      end)
    elseif m.kind == "variable" and m.var then
      vim.ui.input({ prompt = string.format("Set %s = ", m.var.name), default = m.var.value or "" }, function(val)
        if val ~= nil then
          require("nvimdebug.dap_bridge").set_variable(m.session_id, m.container_ref, m.var.name, val)
        end
      end)
    end
  end, "Edit watch or variable")

  map("d", function()
    local m = current_meta()
    if not m then
      return
    end
    if m.kind == "watch" then
      state.remove_watch(m.watch.id)
    elseif m.kind == "breakpoint" then
      require("nvimdebug.dap_bridge").toggle_breakpoint(m.filepath, m.bp.line)
    end
  end, "Delete watch or breakpoint")

  map("<Space>", function()
    local m = current_meta()
    if not m then
      return
    end
    local bridge = require("nvimdebug.dap_bridge")
    if m.kind == "breakpoint" then
      bridge.toggle_breakpoint_enabled(m.filepath, m.bp.line)
    elseif m.kind == "exception_filter" then
      bridge.toggle_exception_filter(m.filter)
    end
  end, "Toggle breakpoint enabled")

  map("c", function()
    local m = current_meta()
    if m and m.kind == "breakpoint" then
      require("nvimdebug.dap_bridge").set_conditional_breakpoint(m.filepath, m.bp.line)
    end
  end, "Edit breakpoint condition")

  map("w", function()
    local m = current_meta()
    if m and m.kind == "variable" and m.var then
      local expr = m.var.evaluateName or m.var.name
      state.add_watch(expr)
      require("nvimdebug.dap_bridge").refresh_watches()
    end
  end, "Add variable to watch")

  map("y", function()
    local m = current_meta()
    if m and m.kind == "variable" and m.var then
      vim.fn.setreg("+", tostring(m.var.value or ""))
      vim.notify("Copied value to clipboard", vim.log.levels.INFO)
    elseif m and m.kind == "watch" and m.watch then
      vim.fn.setreg("+", tostring(m.watch.value or ""))
      vim.notify("Copied watch value to clipboard", vim.log.levels.INFO)
    end
  end, "Copy value")

  for idx, sec in ipairs(config.get().sidebar.sections) do
    map(tostring(idx), function()
      for row, item in ipairs(last_meta) do
        if item.kind == "section" and item.section == sec and win and vim.api.nvim_win_is_valid(win) then
          vim.api.nvim_win_set_cursor(win, { row, 0 })
          return
        end
      end
    end, "Jump to " .. sec)
  end

  map("q", M.close, "Close sidebar")
end

---Render current state into the sidebar buffer if open.
function M.render()
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local built = M.build_lines(state.get())
  last_meta = built.line_meta

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, built.lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, ns, hl.group, hl.row, hl.col_start, hl.col_end)
  end
end

---Open the sidebar window (creating its buffer if needed).
function M.open()
  if win and vim.api.nvim_win_is_valid(win) then
    M.render()
    return win
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "nvimdebug_sidebar"
    vim.api.nvim_buf_set_name(buf, "nvimdebug://sidebar")
    setup_keymaps(buf)
  end

  local cfg = config.get().sidebar
  local prev = vim.api.nvim_get_current_win()
  local split_cmd = cfg.position == "right" and "botright vertical split" or "topleft vertical split"
  vim.cmd(split_cmd)
  win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_width(win, cfg.width)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].wrap = false
  vim.wo[win].winfixwidth = true
  vim.wo[win].cursorline = true

  M.render()
  if vim.api.nvim_win_is_valid(prev) then
    vim.api.nvim_set_current_win(prev)
  end
  return win
end

function M.close()
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  win = nil
end

function M.is_open()
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

return M
