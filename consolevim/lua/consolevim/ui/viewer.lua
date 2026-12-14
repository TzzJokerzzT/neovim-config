-- Chronological Log Viewer bottom split with inline expandable details,
-- floating inspector launch (<CR>), safe goto (gf), and level/source/text filtering.

local config = require("consolevim.config")
local inspector = require("consolevim.ui.inspector")
local store = require("consolevim.store")

local M = {}

local ns = vim.api.nvim_create_namespace("consolevim_viewer")
local buf = nil
local win = nil
local last_meta = {}

local LEVELS = { "all", "log", "info", "warn", "error", "debug" }
local SOURCES = { "all", "node", "bun", "browser" }

local filter_state = {
  level = "all",
  source = "all",
  query = "",
}

local expand_state = {
  entries = {}, -- entry_id -> boolean
  nodes = {}, -- "entry_id:path_key" -> boolean
}

local LEVEL_HLS = {
  log = "ConsoleVimLog",
  info = "ConsoleVimInfo",
  warn = "ConsoleVimWarn",
  error = "ConsoleVimError",
  debug = "ConsoleVimDebug",
}

local function one_line(s)
  return (tostring(s or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
end

local function next_in(list, cur)
  for i, v in ipairs(list) do
    if v == cur then
      return list[(i % #list) + 1]
    end
  end
  return list[1]
end

local function has_details(e)
  if type(e.args) == "table" and #e.args > 0 then
    return true
  end
  if type(e.stack) == "string" and e.stack ~= "" then
    return true
  end
  return false
end

local function value_hl(vtype)
  if vtype == "string" then
    return "ConsoleVimString"
  elseif vtype == "number" or vtype == "bigint" then
    return "ConsoleVimNumber"
  elseif vtype == "boolean" then
    return "ConsoleVimBoolean"
  elseif vtype == "error" then
    return "ConsoleVimError"
  end
  return "Normal"
end

local function append_inline_node(lines, hls, meta_list, entry, label, node, path_key, depth, exp_nodes, ic)
  local children = type(node) == "table" and node.children or nil
  local expandable = type(children) == "table" and #children > 0
  local full_key = tostring(entry.id) .. ":" .. path_key
  local is_open = exp_nodes[full_key]
  if is_open == nil and depth <= 1 and expandable then
    is_open = true
    exp_nodes[full_key] = true
  end

  local indent = "     " .. string.rep("  ", depth)
  local prefix = expandable and ((is_open and ic.expanded or ic.collapsed) .. " ") or "  "
  local safe_label = label and one_line(label) or nil
  local key_part = safe_label and (safe_label .. ": ") or ""
  local preview = one_line(type(node) == "table" and (node.preview or "") or node)
  local line = string.format("%s%s%s%s", indent, prefix, key_part, preview)

  local row = #lines
  lines[#lines + 1] = line
  meta_list[#meta_list + 1] = {
    kind = "node",
    entry = entry,
    full_key = full_key,
    expandable = expandable,
  }

  local ks = #indent + #prefix
  if safe_label then
    hls[#hls + 1] = { row = row, col_start = ks, col_end = ks + #safe_label, group = "ConsoleVimKey" }
  end
  local vs = ks + #key_part
  local vhl = value_hl(type(node) == "table" and node.type or "string")
  hls[#hls + 1] = { row = row, col_start = vs, col_end = #line, group = vhl }

  if expandable and is_open then
    for i, child in ipairs(children) do
      local ckey = string.format("%s.%d:%s", path_key, i, tostring(child.key or i))
      append_inline_node(lines, hls, meta_list, entry, tostring(child.key or i), child.value, ckey, depth + 1, exp_nodes, ic)
    end
  end
end

---Build pure lines, highlights, and line metadata for the chronological viewer.
---@param entries table[]
---@param fstate table
---@param estate? table
---@return { lines: string[], highlights: table[], line_meta: table[] }
function M.build_lines(entries, fstate, estate)
  local ic = config.get().icons
  estate = estate or expand_state
  local exp_entries = estate.entries or {}
  local exp_nodes = estate.nodes or {}
  local lines = {}
  local hls = {}
  local meta_list = {}

  local header = one_line(string.format(
    " CONSOLEVIM LOGS (%d)  [Level: %s | Source: %s | Query: %q]  (<CR>: float | <Space>/o: inline | gf: goto | f: level | s: source | /: search | C: clear)",
    #entries,
    fstate.level or "all",
    fstate.source or "all",
    fstate.query or ""
  ))
  lines[#lines + 1] = header
  meta_list[#meta_list + 1] = { kind = "header" }
  hls[#hls + 1] = { row = 0, col_start = 0, col_end = #header, group = "ConsoleVimHeader" }

  lines[#lines + 1] = string.rep("─", 96)
  meta_list[#meta_list + 1] = { kind = "sep" }

  if #entries == 0 then
    local empty = "  (No matching logs)"
    lines[#lines + 1] = empty
    meta_list[#meta_list + 1] = { kind = "empty" }
    hls[#hls + 1] = { row = 2, col_start = 2, col_end = #empty, group = "Comment" }
    return { lines = lines, highlights = hls, line_meta = meta_list }
  end

  for _, e in ipairs(entries) do
    local row = #lines
    local icon = one_line(ic[e.level] or ic.log)
    local loc = one_line(
      e.file and string.format("%s:%s", vim.fn.fnamemodify(e.file, ":."), tostring(e.line or "?")) or "unknown"
    )
    local src = one_line(e.source == "browser" and "web" or (e.source or "node"))
    local preview = one_line(e.preview)
    local detail_capable = has_details(e)
    local is_expanded = detail_capable and exp_entries[e.id] == true
    local arrow = detail_capable and (is_expanded and ic.expanded or ic.collapsed) or " "

    local line = string.format(" %s %s [%s] %-28s │ %s", arrow, icon, src, loc, preview)
    lines[#lines + 1] = line
    meta_list[#meta_list + 1] = { kind = "entry", entry = e, expandable = detail_capable }

    local hl = e.stale and "ConsoleVimStale" or (LEVEL_HLS[e.level] or "ConsoleVimLog")
    local icon_start = 2 + #arrow
    hls[#hls + 1] = { row = row, col_start = icon_start, col_end = icon_start + #icon, group = hl }
    local src_start = icon_start + #icon + 1
    local src_end = src_start + #src + 2
    hls[#hls + 1] = {
      row = row,
      col_start = src_start,
      col_end = src_end,
      group = e.source == "browser" and "ConsoleVimSourceBrowser" or "ConsoleVimSourceNode",
    }

    if is_expanded then
      local args = e.args or {}
      if #args > 0 then
        for i, arg in ipairs(args) do
          local label = #args > 1 and ("arg" .. tostring(i - 1)) or nil
          append_inline_node(lines, hls, meta_list, e, label, arg, "arg" .. tostring(i), 0, exp_nodes, ic)
        end
      end
      if type(e.stack) == "string" and e.stack ~= "" then
        local st_title = "     Stack trace:"
        local st_row = #lines
        lines[#lines + 1] = st_title
        meta_list[#meta_list + 1] = { kind = "stack", entry = e }
        hls[#hls + 1] = { row = st_row, col_start = 5, col_end = #st_title, group = "ConsoleVimError" }
        for sline in e.stack:gmatch("[^\r\n]+") do
          local s_clean = "       " .. one_line(sline)
          local s_row = #lines
          lines[#lines + 1] = s_clean
          meta_list[#meta_list + 1] = { kind = "stack", entry = e }
          hls[#hls + 1] = { row = s_row, col_start = 7, col_end = #s_clean, group = "Comment" }
        end
      end
    end
  end

  return { lines = lines, highlights = hls, line_meta = meta_list }
end

---Safely jump to an entry's source file ONLY if it exists on disk.
---@param e table|nil
---@return boolean jumped
function M.jump_to_entry(e)
  if not e or not e.file or e.file == "" then
    vim.notify("consolevim: this log has no mapped source file", vim.log.levels.INFO)
    return false
  end
  if not (vim.uv or vim.loop).fs_stat(e.file) then
    vim.notify("consolevim: source file not found on disk (" .. tostring(e.file) .. ")", vim.log.levels.INFO)
    return false
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(w)
    if vim.bo[b].buftype == "" then
      vim.api.nvim_set_current_win(w)
      vim.cmd("edit " .. vim.fn.fnameescape(e.file))
      pcall(vim.api.nvim_win_set_cursor, w, { e.line or 1, 0 })
      return true
    end
  end
  return false
end

---@param opts? { preserve_cursor?: boolean }
function M.render(opts)
  opts = opts or {}
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local was_at_bottom = true
  local prev_cursor = nil
  if win and vim.api.nvim_win_is_valid(win) then
    local prev_count = vim.api.nvim_buf_line_count(buf)
    prev_cursor = vim.api.nvim_win_get_cursor(win)
    was_at_bottom = prev_cursor[1] >= prev_count
  end

  local entries = store.query_stream(filter_state)
  local built = M.build_lines(entries, filter_state, expand_state)
  last_meta = built.line_meta

  local safe_lines = {}
  for i, l in ipairs(built.lines) do
    safe_lines[i] = one_line(l)
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, safe_lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, ns, hl.group, hl.row, hl.col_start, hl.col_end)
  end

  if win and vim.api.nvim_win_is_valid(win) then
    if opts.preserve_cursor and prev_cursor then
      local clamped = math.max(1, math.min(prev_cursor[1], #safe_lines))
      pcall(vim.api.nvim_win_set_cursor, win, { clamped, prev_cursor[2] })
    elseif was_at_bottom or vim.api.nvim_get_current_win() ~= win then
      pcall(vim.api.nvim_win_set_cursor, win, { #safe_lines, 0 })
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

local function toggle_inline_at_cursor()
  local m = current_meta()
  if not m or not m.entry then
    return
  end
  if m.kind == "node" and m.expandable then
    expand_state.nodes[m.full_key] = not expand_state.nodes[m.full_key]
    M.render({ preserve_cursor = true })
  elseif m.kind == "entry" and m.expandable then
    expand_state.entries[m.entry.id] = not expand_state.entries[m.entry.id]
    M.render({ preserve_cursor = true })
  elseif m.kind == "stack" then
    expand_state.entries[m.entry.id] = false
    M.render({ preserve_cursor = true })
  end
end

local function setup_keymaps(b)
  local map = function(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = b, silent = true, nowait = true })
  end

  map("<CR>", function()
    local m = current_meta()
    if not m or not m.entry then
      return
    end
    if m.kind == "node" and m.expandable then
      expand_state.nodes[m.full_key] = not expand_state.nodes[m.full_key]
      M.render({ preserve_cursor = true })
      return
    end
    inspector.open_entry(m.entry)
  end)

  map("i", function()
    local m = current_meta()
    if m and m.entry then
      inspector.open_entry(m.entry)
    end
  end)

  map("<Space>", toggle_inline_at_cursor)
  map("o", toggle_inline_at_cursor)
  map("l", toggle_inline_at_cursor)

  map("h", function()
    local m = current_meta()
    if not m or not m.entry then
      return
    end
    if m.kind == "node" and m.expandable and expand_state.nodes[m.full_key] then
      expand_state.nodes[m.full_key] = false
      M.render({ preserve_cursor = true })
    else
      expand_state.entries[m.entry.id] = false
      M.render({ preserve_cursor = true })
    end
  end)

  map("gf", function()
    local m = current_meta()
    if m and m.entry then
      M.jump_to_entry(m.entry)
    end
  end)
  map("g", function()
    local m = current_meta()
    if m and m.entry then
      M.jump_to_entry(m.entry)
    end
  end)

  map("y", function()
    local m = current_meta()
    if not m or not m.entry then
      return
    end
    local plain = {}
    for _, a in ipairs(m.entry.args or {}) do
      table.insert(plain, inspector.node_to_plain(a))
    end
    local data = #plain == 1 and plain[1] or (#plain > 1 and plain or m.entry.preview)
    vim.fn.setreg("+", vim.json.encode(data))
    vim.notify("Copied JSON log payload", vim.log.levels.INFO)
  end)

  map("f", function()
    filter_state.level = next_in(LEVELS, filter_state.level)
    M.render({ preserve_cursor = true })
  end)

  map("s", function()
    filter_state.source = next_in(SOURCES, filter_state.source)
    M.render({ preserve_cursor = true })
  end)

  map("/", function()
    vim.ui.input({ prompt = "Filter query: ", default = filter_state.query }, function(q)
      if q ~= nil then
        filter_state.query = q
        M.render()
      end
    end)
  end)

  map("x", function()
    filter_state = { level = "all", source = "all", query = "" }
    M.render()
  end)

  map("C", function()
    expand_state = { entries = {}, nodes = {} }
    store.clear_all()
  end)

  map("q", M.close)
end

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
    vim.bo[buf].filetype = "consolevim_viewer"
    vim.api.nvim_buf_set_name(buf, "consolevim://viewer")
    setup_keymaps(buf)
  end

  local cfg = config.get().viewer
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

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

return M
