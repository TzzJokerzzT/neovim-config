-- Floating interactive tree inspector for logs on the current cursor line.

local config = require("consolevim.config")
local store = require("consolevim.store")

local M = {}

local ns = vim.api.nvim_create_namespace("consolevim_inspector")
local buf = nil
local win = nil
local current_target = nil -- { file, line, standalone_entry, float_mode }
local view_state = {
  index = 1, -- 1-based invocation index (defaults to latest)
  show_all = false,
  expanded = {}, -- path_key -> boolean
}
local last_meta = {}

local function one_line(s)
  return (tostring(s or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
end

local function add_line(lines, hls, meta_list, text, spans, meta)
  local row = #lines
  lines[#lines + 1] = one_line(text)
  meta_list[#meta_list + 1] = meta or {}
  for _, sp in ipairs(spans or {}) do
    hls[#hls + 1] = { row = row, col_start = sp[1], col_end = sp[2], group = sp[3] }
  end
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

local function append_node(lines, hls, meta_list, label, node, path_key, depth, expanded_map, ic)
  local children = type(node) == "table" and node.children or nil
  local expandable = type(children) == "table" and #children > 0
  local is_open = expanded_map[path_key]
  if is_open == nil and depth <= 2 and expandable then
    is_open = true
    expanded_map[path_key] = true
  end

  local indent = string.rep("  ", depth)
  local prefix = expandable and ((is_open and ic.expanded or ic.collapsed) .. " ") or "  "
  local safe_label = label and one_line(label) or nil
  local key_part = safe_label and (safe_label .. ": ") or ""
  local preview = one_line(type(node) == "table" and (node.preview or "") or node)
  local line = string.format("%s%s%s%s", indent, prefix, key_part, preview)

  local spans = {}
  local ks = #indent + #prefix
  if safe_label then
    table.insert(spans, { ks, ks + #safe_label, "ConsoleVimKey" })
  end
  local vs = ks + #key_part
  local vhl = value_hl(type(node) == "table" and node.type or "string")
  table.insert(spans, { vs, #line, vhl })

  add_line(lines, hls, meta_list, line, spans, {
    kind = "node",
    path_key = path_key,
    expandable = expandable,
  })

  if expandable and is_open then
    for i, child in ipairs(children) do
      local ckey = string.format("%s.%d:%s", path_key, i, tostring(child.key or i))
      append_node(lines, hls, meta_list, tostring(child.key or i), child.value, ckey, depth + 1, expanded_map, ic)
    end
  end
end

---Convert a serialized argument node into a plain Lua value for JSON copying.
---@param node any
---@return any
function M.node_to_plain(node)
  if type(node) ~= "table" then
    return node
  end
  if node.type == "string" then
    local ok, s = pcall(vim.json.decode, node.preview)
    return ok and s or node.preview
  elseif node.type == "number" then
    return tonumber(node.preview) or node.preview
  elseif node.type == "boolean" then
    return node.preview == "true"
  elseif node.type == "null" then
    return vim.NIL
  elseif node.type == "array" and type(node.children) == "table" then
    local arr = {}
    for _, ch in ipairs(node.children) do
      if ch.key ~= "..." then
        table.insert(arr, M.node_to_plain(ch.value))
      end
    end
    return arr
  elseif type(node.children) == "table" then
    local obj = {}
    for _, ch in ipairs(node.children) do
      if ch.key ~= "..." then
        obj[tostring(ch.key)] = M.node_to_plain(ch.value)
      end
    end
    return obj
  end
  return node.preview
end

---Build pure lines, highlight spans, and line metadata for the inspector.
---@param lbucket table
---@param vstate table { index, show_all, expanded }
---@param file? string
---@param line_num? number
---@return { lines: string[], highlights: table[], line_meta: table[] }
function M.build_lines(lbucket, vstate, file, line_num)
  local ic = config.get().icons
  local lines = {}
  local hls = {}
  local meta_list = {}

  local entries = lbucket and lbucket.entries or {}
  if #entries == 0 then
    add_line(lines, hls, meta_list, "No logs recorded on this line.", { { 0, 30, "Comment" } })
    return { lines = lines, highlights = hls, line_meta = meta_list }
  end

  local idx = math.max(1, math.min(vstate.index or #entries, #entries))
  local entry = entries[idx]
  local rel = file and vim.fn.fnamemodify(file, ":.") or "?"
  local header = one_line(string.format(
    " %s:%s  [%s | %s]  #%d/%d%s",
    rel,
    tostring(line_num or entry.line or "?"),
    entry.level or "log",
    entry.source or "node",
    idx,
    #entries,
    entry.delta_ms and string.format(" (+%dms)", entry.delta_ms) or ""
  ))
  add_line(lines, hls, meta_list, header, { { 0, #header, "ConsoleVimHeader" } })
  local hint = " <CR>/l: expand | h: collapse | [/]: prev/next | a: all | gf: goto | y: copy | q: close"
  add_line(lines, hls, meta_list, hint, { { 0, #hint, "Comment" } })
  add_line(lines, hls, meta_list, string.rep("─", 72), {})

  if vstate.show_all then
    for i, e in ipairs(entries) do
      local tag = one_line(
        string.format(
          "#%d [%s]%s: %s",
          i,
          e.level or "log",
          e.delta_ms and (" +" .. e.delta_ms .. "ms") or "",
          e.preview or ""
        )
      )
      add_line(lines, hls, meta_list, tag, {
        { 0, #tag, i == idx and "ConsoleVimHeader" or "Normal" },
      }, { kind = "entry", index = i })
    end
  else
    local args = entry.args or {}
    if #args == 0 then
      local raw_preview = tostring(entry.preview or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
      for _, pline in ipairs(vim.split(raw_preview, "\n", { plain = true })) do
        add_line(lines, hls, meta_list, "  " .. pline, { { 2, 2 + #pline, "Normal" } })
      end
    else
      for i, arg in ipairs(args) do
        local label = #args > 1 and ("arg" .. tostring(i - 1)) or nil
        local pkey = string.format("e%d.arg%d", idx, i)
        append_node(lines, hls, meta_list, label, arg, pkey, 0, vstate.expanded, ic)
      end
    end
    if entry.stack and entry.stack ~= "" then
      add_line(lines, hls, meta_list, "", {})
      add_line(lines, hls, meta_list, "Stack trace:", { { 0, 12, "ConsoleVimError" } })
      for sline in entry.stack:gmatch("[^\r\n]+") do
        add_line(lines, hls, meta_list, "  " .. sline, { { 2, 2 + #sline, "Comment" } })
      end
    end
  end

  return { lines = lines, highlights = hls, line_meta = meta_list }
end

local function active_bucket()
  if not current_target then
    return nil
  end
  if current_target.file and current_target.line then
    local lb = store.get_line(current_target.file, current_target.line)
    if lb and #lb.entries > 0 then
      return lb
    end
  end
  if current_target.standalone_entry then
    return { count = 1, entries = { current_target.standalone_entry } }
  end
  return nil
end

local function compute_editor_geometry(anchor, width, height, float_mode)
  local max_row = math.max(1, vim.o.lines - height - 3)
  local max_col = math.max(0, vim.o.columns - width - 2)
  if float_mode == "center" or not anchor then
    return math.max(1, math.floor((vim.o.lines - height) / 2) - 1), math.max(0, math.floor((vim.o.columns - width) / 2))
  end
  -- Place 1 row below cursor line; flip above if it would overflow bottom
  local row = anchor.row
  if row + height + 2 > vim.o.lines - 1 then
    row = math.max(1, anchor.row - height - 3)
  end
  local col = math.min(anchor.col, max_col)
  return math.min(math.max(1, row), max_row), math.max(0, col)
end

local function capture_screen_anchor()
  local src_win = vim.api.nvim_get_current_win()
  local cur = vim.api.nvim_win_get_cursor(src_win)
  local sp = vim.fn.screenpos(src_win, cur[1], cur[2] + 1)
  if not sp or sp.row == 0 then
    return nil
  end
  return { row = sp.row, col = math.max(0, sp.col - 1) }
end

local function render_inspector()
  if not current_target or not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local lbucket = active_bucket()
  local built = M.build_lines(lbucket, view_state, current_target.file, current_target.line)
  last_meta = built.line_meta

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, built.lines)
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(built.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, ns, hl.group, hl.row, hl.col_start, hl.col_end)
  end

  if win and vim.api.nvim_win_is_valid(win) then
    local cfg = config.get().inspector
    local max_w = 56
    for _, l in ipairs(built.lines) do
      max_w = math.max(max_w, vim.fn.strdisplaywidth(l) + 2)
    end
    local width = math.min(max_w, cfg.max_width or 96)
    local height = math.min(math.max(4, #built.lines), cfg.max_height or 28)
    local row, col = compute_editor_geometry(current_target.anchor, width, height, current_target.float_mode)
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

  local function toggle_or_jump()
    if not win or not vim.api.nvim_win_is_valid(win) then
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local m = last_meta[row]
    if not m then
      return
    end
    if m.kind == "entry" and m.index then
      view_state.index = m.index
      view_state.show_all = false
      render_inspector()
    elseif m.kind == "node" and m.expandable then
      view_state.expanded[m.path_key] = not view_state.expanded[m.path_key]
      render_inspector()
    end
  end

  map("<CR>", toggle_or_jump)
  map("l", toggle_or_jump)
  map("h", function()
    if not win or not vim.api.nvim_win_is_valid(win) then
      return
    end
    local row = vim.api.nvim_win_get_cursor(win)[1]
    local m = last_meta[row]
    if m and m.kind == "node" and m.expandable then
      view_state.expanded[m.path_key] = false
      render_inspector()
    end
  end)

  map("]", function()
    local lbucket = active_bucket()
    if lbucket and #lbucket.entries > 0 then
      view_state.index = math.min(#lbucket.entries, view_state.index + 1)
      render_inspector()
    end
  end)
  map("[", function()
    if view_state.index > 1 then
      view_state.index = view_state.index - 1
      render_inspector()
    end
  end)
  map("a", function()
    view_state.show_all = not view_state.show_all
    render_inspector()
  end)
  map("gf", function()
    local target_file = current_target and current_target.file
    local target_line = current_target and current_target.line
    if not target_file or target_file == "" or not (vim.uv or vim.loop).fs_stat(target_file) then
      vim.notify("consolevim: source file not found on disk (" .. tostring(target_file or "unknown") .. ")", vim.log.levels.INFO)
      return
    end
    M.close()
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local wb = vim.api.nvim_win_get_buf(w)
      if vim.bo[wb].buftype == "" then
        vim.api.nvim_set_current_win(w)
        vim.cmd("edit " .. vim.fn.fnameescape(target_file))
        pcall(vim.api.nvim_win_set_cursor, w, { target_line or 1, 0 })
        return
      end
    end
  end)
  map("y", function()
    local lbucket = active_bucket()
    local entry = lbucket and lbucket.entries[view_state.index]
    if entry then
      local plain = {}
      for _, a in ipairs(entry.args or {}) do
        table.insert(plain, M.node_to_plain(a))
      end
      local data = #plain == 1 and plain[1] or plain
      vim.fn.setreg("+", vim.json.encode(data))
      vim.notify("Copied JSON log payload", vim.log.levels.INFO)
    end
  end)
  map("d", function()
    if current_target and current_target.file and current_target.line then
      store.clear_line(current_target.file, current_target.line)
    end
    M.close()
  end)
  map("q", M.close)
  map("<Esc>", M.close)
end

local function open_window(target, initial_index)
  if target.float_mode ~= "center" and not target.anchor then
    target.anchor = capture_screen_anchor()
  end

  current_target = target
  view_state = {
    index = initial_index or 1,
    show_all = false,
    expanded = {},
  }

  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "consolevim_inspector"
    setup_keymaps(buf)
  end

  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end

  local init_row, init_col = compute_editor_geometry(target.anchor, 72, 10, target.float_mode)
  win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = init_row,
    col = init_col,
    width = 72,
    height = 10,
    style = "minimal",
    border = "rounded",
    title = " ConsoleVim Inspector ",
    title_pos = "left",
  })
  vim.wo[win].winhighlight = "FloatBorder:ConsoleVimBorder"
  render_inspector()
  local lcount = vim.api.nvim_buf_line_count(buf)
  if lcount >= 4 then
    pcall(vim.api.nvim_win_set_cursor, win, { 4, 0 })
  end
  return win
end

---Open the floating inspector directly for any specific log entry (even if unmapped/chunk).
---@param entry table
function M.open_entry(entry)
  if type(entry) ~= "table" then
    return nil
  end
  local idx = 1
  if entry.file and entry.line then
    local lb = store.get_line(entry.file, entry.line)
    if lb and #lb.entries > 0 then
      idx = #lb.entries
      for i, item in ipairs(lb.entries) do
        if item.id == entry.id then
          idx = i
          break
        end
      end
    end
  end
  return open_window({
    file = entry.file,
    line = entry.line,
    standalone_entry = entry,
    float_mode = "center",
  }, idx)
end

---Open the floating inspector for `file:line` (defaults to current cursor line).
---@param file? string
---@param line_num? number
function M.open(file, line_num)
  file = file or vim.api.nvim_buf_get_name(0)
  line_num = line_num or vim.api.nvim_win_get_cursor(0)[1]
  if file == "" then
    return
  end

  local lbucket = store.get_line(file, line_num)
  if not lbucket or #lbucket.entries == 0 then
    vim.notify("consolevim: no logs on this line", vim.log.levels.INFO)
    return
  end

  return open_window({
    file = file,
    line = line_num,
    float_mode = "cursor",
  }, #lbucket.entries)
end

function M.close()
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  win = nil
end

return M
