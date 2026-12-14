-- Bottom Debug Console & Output drawer with expandable results and eval prompt.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_drawer")
local buf = nil
local win = nil
local last_meta = {}
local eval_history = {}

local function one_line(s)
  return (tostring(s or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
end

local function split_lines(s)
  local normalized = tostring(s or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  return vim.split(normalized, "\n", { plain = true })
end

local function add_line(lines, hls, meta_list, text, hl_spans, meta)
  local row = #lines
  lines[#lines + 1] = one_line(text)
  meta_list[#meta_list + 1] = meta or {}
  for _, sp in ipairs(hl_spans or {}) do
    hls[#hls + 1] = { row = row, col_start = sp[1], col_end = sp[2], group = sp[3] }
  end
end

local function append_var_children(lines, hls, meta_list, session, ref, depth, ic)
  local vars = session.vars_by_ref[ref] or {}
  local indent = string.rep("  ", depth)
  for _, v in ipairs(vars) do
    local child_ref = v.variablesReference or 0
    local expandable = child_ref > 0
    local expanded = expandable and session.expanded_refs[child_ref] == true
    local prefix = expandable and (expanded and ic.expanded .. " " or ic.collapsed .. " ") or "  "
    local vname = one_line(v.name)
    local vval = one_line(v.value)
    local line = string.format("%s%s%s: %s", indent, prefix, vname, vval)
    local ns_pos = #indent + #prefix
    local ne_pos = ns_pos + #vname
    add_line(lines, hls, meta_list, line, {
      { ns_pos, ne_pos, "NvimDebugVarName" },
      { ne_pos + 2, #line, "NvimDebugVarValue" },
    }, { kind = "var", session_id = session.id, var = v })
    if expanded then
      append_var_children(lines, hls, meta_list, session, child_ref, depth + 1, ic)
    end
  end
end

---Build pure drawer lines, highlights, and metadata.
---@param st? table
---@return { lines: string[], highlights: table[], line_meta: table[] }
function M.build_lines(st)
  st = st or state.get()
  local ic = config.get().icons
  local tab = st.active_drawer_tab or "console"
  local lines = {}
  local hls = {}
  local meta_list = {}

  local c_label = "[ Debug Console ]"
  local o_label = "[ Output ]"
  local header = string.format(" %s   %s   (i: eval | <Tab>: switch | C: clear | q: close)", c_label, o_label)
  add_line(lines, hls, meta_list, header, {
    { 1, 1 + #c_label, tab == "console" and "NvimDebugConsoleTabActive" or "NvimDebugConsoleTabInactive" },
    { 4 + #c_label, 4 + #c_label + #o_label, tab == "output" and "NvimDebugConsoleTabActive" or "NvimDebugConsoleTabInactive" },
  }, { kind = "tabs" })
  add_line(lines, hls, meta_list, string.rep("─", 72), {}, { kind = "sep" })

  local active = st.active_session_id and st.sessions[st.active_session_id] or nil

  if tab == "console" then
    if #st.console_entries == 0 then
      add_line(lines, hls, meta_list, "  (Debug Console empty — press 'i' to evaluate expression)", {
        { 2, 59, "Comment" },
      }, { kind = "empty" })
    else
      for _, entry in ipairs(st.console_entries) do
        local ref = entry.variables_ref or 0
        local expandable = ref > 0
        local prefix = ""
        local hl = "Normal"
        if entry.kind == "input" then
          prefix = "> "
          hl = "NvimDebugConsolePrompt"
        elseif entry.kind == "error" then
          prefix = "✖ "
          hl = "NvimDebugConsoleError"
        elseif entry.kind == "result" then
          prefix = expandable and (entry.expanded and ic.expanded .. " " or ic.collapsed .. " ") or "◀ "
          hl = "NvimDebugVarValue"
        else
          prefix = "  "
        end
        local parts = split_lines(entry.text)
        for i, part in ipairs(parts) do
          local line = (i == 1 and prefix or "  ") .. part
          add_line(lines, hls, meta_list, line, { { 0, #line, hl } }, {
            kind = "entry",
            entry = entry,
            session_id = active and active.id or nil,
          })
        end
        if expandable and entry.expanded and active then
          append_var_children(lines, hls, meta_list, active, ref, 1, ic)
        end
      end
    end
  else
    if #st.output_entries == 0 then
      add_line(lines, hls, meta_list, "  (No debug output yet)", { { 2, 23, "Comment" } }, { kind = "empty" })
    else
      for _, entry in ipairs(st.output_entries) do
        local cat = one_line(entry.category or "out")
        local hl = entry.category == "stderr" and "NvimDebugConsoleError" or "Normal"
        local parts = split_lines(entry.text)
        for i, part in ipairs(parts) do
          local line = i == 1 and string.format("[%s] %s", cat, part) or ("  " .. part)
          add_line(lines, hls, meta_list, line, { { 0, #line, hl } }, { kind = "output", entry = entry })
        end
      end
    end
  end

  return { lines = lines, highlights = hls, line_meta = meta_list }
end

local function jump_to_entry(entry)
  if not entry or not entry.file or not entry.line then
    return
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].buftype == "" then
      vim.api.nvim_set_current_win(w)
      vim.cmd("edit " .. vim.fn.fnameescape(entry.file))
      pcall(vim.api.nvim_win_set_cursor, w, { entry.line, 0 })
      return
    end
  end
end

local function prompt_eval()
  vim.ui.input({ prompt = "Debug Console > " }, function(expr)
    if not expr or expr == "" then
      return
    end
    table.insert(eval_history, expr)
    state.append_console({ kind = "input", text = expr })
    require("nvimdebug.dap_bridge").evaluate(expr, "repl", function(err, resp)
      if err then
        state.append_console({ kind = "error", text = err.message or tostring(err) })
      elseif resp then
        state.append_console({
          kind = "result",
          text = resp.result or "",
          type = resp.type,
          variables_ref = resp.variablesReference or 0,
        })
      end
    end)
  end)
end

local function setup_keymaps(b)
  local map = function(lhs, fn, desc)
    vim.keymap.set("n", lhs, fn, { buffer = b, silent = true, nowait = true, desc = desc })
  end

  map("i", prompt_eval, "Evaluate expression")
  map("<Tab>", function()
    local st = state.get()
    st.active_drawer_tab = st.active_drawer_tab == "console" and "output" or "console"
    state.notify("console")
  end, "Switch Console/Output tab")

  map("<CR>", function()
    if not win or not vim.api.nvim_win_is_valid(win) then
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local m = last_meta[row]
    if not m then
      return
    end
    local bridge = require("nvimdebug.dap_bridge")
    if m.kind == "entry" and m.entry then
      if (m.entry.variables_ref or 0) > 0 and m.session_id then
        m.entry.expanded = not m.entry.expanded
        if m.entry.expanded then
          bridge.fetch_variables(m.session_id, m.entry.variables_ref, function()
            state.notify("console")
          end)
        else
          state.notify("console")
        end
      elseif m.entry.file and m.entry.line then
        jump_to_entry(m.entry)
      end
    elseif m.kind == "var" and m.var and (m.var.variablesReference or 0) > 0 then
      local expanded = state.toggle_var_expanded(m.session_id, m.var.variablesReference)
      if expanded then
        bridge.fetch_variables(m.session_id, m.var.variablesReference, function()
          state.notify("console")
        end)
      else
        state.notify("console")
      end
    elseif m.kind == "output" and m.entry and m.entry.file and m.entry.line then
      jump_to_entry(m.entry)
    end
  end, "Expand or jump")

  map("C", function()
    state.clear_drawer()
  end, "Clear active drawer tab")

  map("q", M.close, "Close drawer")
end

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

  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_set_cursor, win, { #built.lines, 0 })
  end
end

function M.open(tab)
  if tab then
    state.get().active_drawer_tab = tab
  end
  if win and vim.api.nvim_win_is_valid(win) then
    M.render()
    return win
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "nvimdebug_drawer"
    vim.api.nvim_buf_set_name(buf, "nvimdebug://drawer")
    setup_keymaps(buf)
  end

  local cfg = config.get().drawer
  local prev = vim.api.nvim_get_current_win()
  vim.cmd("botright split")
  win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_height(win, cfg.height)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].winfixheight = true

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

function M.toggle(tab)
  if M.is_open() then
    M.close()
  else
    M.open(tab)
  end
end

return M
