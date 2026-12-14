-- Interactive expandable hover inspector for variables and expressions.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_hover")
local buf = nil
local win = nil
local current_root = nil
local last_meta = {}

---Extract a dotted/bracketed expression under the cursor or visual selection.
---@param is_visual? boolean
---@return string
function M.extract_expression(is_visual)
  if is_visual then
    local _, ls, cs = unpack(vim.fn.getpos("'<"))
    local _, le, ce = unpack(vim.fn.getpos("'>"))
    local lines = vim.api.nvim_buf_get_lines(0, ls - 1, le, false)
    if #lines == 0 then
      return ""
    end
    if #lines == 1 then
      return lines[1]:sub(cs, ce):match("^%s*(.-)%s*$")
    end
    lines[1] = lines[1]:sub(cs)
    lines[#lines] = lines[#lines]:sub(1, ce)
    return table.concat(lines, " "):match("^%s*(.-)%s*$")
  end

  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1 -- 1-based
  if col < 1 or col > #line then
    return vim.fn.expand("<cword>")
  end

  local s = col
  while s > 1 and line:sub(s - 1, s - 1):match("[%w_%.%?]") do
    s = s - 1
  end
  local e = col
  while e < #line and line:sub(e + 1, e + 1):match("[%w_]") do
    e = e + 1
  end
  local expr = line:sub(s, e):gsub("^%.+", ""):gsub("%.+$", "")
  if expr == "" then
    return vim.fn.expand("<cword>")
  end
  return expr
end

local function one_line(s)
  return (tostring(s or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
end

local function append_children(lines, hls, meta_list, session, ref, depth, ic)
  local vars = session and session.vars_by_ref[ref] or {}
  local indent = string.rep("  ", depth)
  for _, v in ipairs(vars) do
    local child_ref = v.variablesReference or 0
    local expandable = child_ref > 0
    local expanded = expandable and session and session.expanded_refs[child_ref] == true
    local prefix = expandable and (expanded and ic.expanded .. " " or ic.collapsed .. " ") or "  "
    local vname = one_line(v.name)
    local vval = one_line(v.value)
    local vtype = v.type and (" : " .. one_line(v.type)) or ""
    local line = string.format("%s%s%s = %s%s", indent, prefix, vname, vval, vtype)
    local ns_pos = #indent + #prefix
    local ne_pos = ns_pos + #vname
    local vs_pos = ne_pos + 3
    local ve_pos = vs_pos + #vval
    local row = #lines
    lines[#lines + 1] = line
    meta_list[#meta_list + 1] = { kind = "var", session_id = session and session.id or nil, var = v }
    hls[#hls + 1] = { row = row, col_start = ns_pos, col_end = ne_pos, group = "NvimDebugVarName" }
    hls[#hls + 1] = { row = row, col_start = vs_pos, col_end = ve_pos, group = "NvimDebugVarValue" }
    if vtype ~= "" then
      hls[#hls + 1] = { row = row, col_start = ve_pos, col_end = #line, group = "NvimDebugVarType" }
    end
    if expanded then
      append_children(lines, hls, meta_list, session, child_ref, depth + 1, ic)
    end
  end
end

---Build lines for the hover floating buffer.
---@param root table { expr, value, type, variables_ref, expanded, session_id }
---@param st? table
---@return { lines: string[], highlights: table[], line_meta: table[] }
function M.build_lines(root, st)
  st = st or state.get()
  local ic = config.get().icons
  local lines = {}
  local hls = {}
  local meta_list = {}

  local ref = root.variables_ref or 0
  local expandable = ref > 0
  local prefix = expandable and (root.expanded and ic.expanded .. " " or ic.collapsed .. " ") or ""
  local rexpr = one_line(root.expr)
  local rval = one_line(root.value)
  local vtype = root.type and (" : " .. one_line(root.type)) or ""
  local top = string.format("%s%s = %s%s", prefix, rexpr, rval, vtype)
  lines[#lines + 1] = top
  meta_list[#meta_list + 1] = { kind = "root", root = root }
  local es = #prefix
  local ee = es + #rexpr
  hls[#hls + 1] = { row = 0, col_start = es, col_end = ee, group = "NvimDebugVarName" }
  hls[#hls + 1] = { row = 0, col_start = ee + 3, col_end = ee + 3 + #rval, group = "NvimDebugVarValue" }

  if expandable and root.expanded then
    local sess = root.session_id and st.sessions[tostring(root.session_id)] or nil
    append_children(lines, hls, meta_list, sess, ref, 1, ic)
  end

  return { lines = lines, highlights = hls, line_meta = meta_list }
end

local function capture_anchor()
  local src_win = vim.api.nvim_get_current_win()
  local cur = vim.api.nvim_win_get_cursor(src_win)
  local sp = vim.fn.screenpos(src_win, cur[1], cur[2] + 1)
  if not sp or sp.row == 0 then
    return nil
  end
  return { row = sp.row, col = math.max(0, sp.col - 1) }
end

local function compute_geometry(anchor, width, height)
  if not anchor then
    return math.max(1, math.floor((vim.o.lines - height) / 2) - 1), math.max(0, math.floor((vim.o.columns - width) / 2))
  end
  local row = anchor.row
  if row + height + 2 > vim.o.lines - 1 then
    row = math.max(1, anchor.row - height - 3)
  end
  local max_row = math.max(1, vim.o.lines - height - 3)
  local max_col = math.max(0, vim.o.columns - width - 2)
  return math.min(math.max(1, row), max_row), math.max(0, math.min(anchor.col, max_col))
end

local function render_hover()
  if not current_root or not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local built = M.build_lines(current_root, state.get())
  last_meta = built.line_meta
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, built.lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, ns, hl.group, hl.row, hl.col_start, hl.col_end)
  end

  if win and vim.api.nvim_win_is_valid(win) then
    local max_w = 32
    for _, l in ipairs(built.lines) do
      max_w = math.max(max_w, vim.fn.strdisplaywidth(l) + 2)
    end
    local width = math.min(max_w, math.floor(vim.o.columns * 0.75))
    local height = math.min(math.max(1, #built.lines), math.floor(vim.o.lines * 0.5))
    local row, col = compute_geometry(current_root.anchor, width, height)
    pcall(vim.api.nvim_win_set_config, win, {
      relative = "editor",
      row = row,
      col = col,
      width = width,
      height = height,
    })
  end
end

local function setup_keymaps(b)
  local map = function(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = b, silent = true, nowait = true })
  end

  local function toggle_node()
    if not win or not vim.api.nvim_win_is_valid(win) then
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local m = last_meta[row]
    if not m then
      return
    end
    local bridge = require("nvimdebug.dap_bridge")
    if m.kind == "root" and (current_root.variables_ref or 0) > 0 then
      current_root.expanded = not current_root.expanded
      if current_root.expanded and current_root.session_id then
        bridge.fetch_variables(current_root.session_id, current_root.variables_ref, render_hover)
      else
        render_hover()
      end
    elseif m.kind == "var" and m.var and (m.var.variablesReference or 0) > 0 then
      local expanded = state.toggle_var_expanded(m.session_id, m.var.variablesReference)
      if expanded then
        bridge.fetch_variables(m.session_id, m.var.variablesReference, render_hover)
      else
        render_hover()
      end
    end
  end

  map("<CR>", toggle_node)
  map("l", toggle_node)
  map("h", function()
    if not win or not vim.api.nvim_win_is_valid(win) then
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local m = last_meta[row]
    if m and m.kind == "root" then
      current_root.expanded = false
      render_hover()
    elseif m and m.kind == "var" and m.var and (m.var.variablesReference or 0) > 0 then
      local s = state.get().sessions[tostring(m.session_id)]
      if s then
        s.expanded_refs[m.var.variablesReference] = false
        render_hover()
      end
    end
  end)

  map("w", function()
    if current_root and current_root.expr then
      state.add_watch(current_root.expr)
      require("nvimdebug.dap_bridge").refresh_watches()
    end
  end)

  map("y", function()
    if current_root then
      vim.fn.setreg("+", tostring(current_root.value or ""))
      vim.notify("Copied hover value", vim.log.levels.INFO)
    end
  end)

  map("q", M.close)
  map("<Esc>", M.close)
end

---Open the hover inspector for the expression under the cursor (or visual selection).
---@param is_visual? boolean
function M.inspect_under_cursor(is_visual)
  local expr = M.extract_expression(is_visual)
  if expr == "" then
    return
  end
  local active = state.active_session()
  if not active then
    vim.notify("nvimdebug: no active debug session", vim.log.levels.INFO)
    return
  end

  local anchor = capture_anchor()
  local bridge = require("nvimdebug.dap_bridge")
  bridge.evaluate(expr, "hover", function(err, resp)
    if err or not resp then
      vim.notify("Hover eval failed: " .. (err and err.message or "unknown error"), vim.log.levels.WARN)
      return
    end

    current_root = {
      expr = expr,
      value = resp.result or "",
      type = resp.type,
      variables_ref = resp.variablesReference or 0,
      expanded = (resp.variablesReference or 0) > 0,
      session_id = active.id,
      anchor = anchor,
    }

    if not buf or not vim.api.nvim_buf_is_valid(buf) then
      buf = vim.api.nvim_create_buf(false, true)
      vim.bo[buf].buftype = "nofile"
      vim.bo[buf].bufhidden = "wipe"
      vim.bo[buf].swapfile = false
      vim.bo[buf].filetype = "nvimdebug_hover"
      setup_keymaps(buf)
    end

    if win and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end

    local init_row, init_col = compute_geometry(anchor, 40, 3)
    win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      row = init_row,
      col = init_col,
      width = 40,
      height = 3,
      style = "minimal",
      border = "rounded",
      title = " Debug Hover ",
      title_pos = "left",
    })

    if current_root.variables_ref > 0 then
      bridge.fetch_variables(active.id, current_root.variables_ref, render_hover)
    else
      render_hover()
    end
  end)
end

function M.close()
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  win = nil
end

return M
