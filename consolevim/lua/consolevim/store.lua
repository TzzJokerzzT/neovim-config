-- Central reactive store for consolevim runtime logs, per-line history,
-- chronological stream, sessions, and stale dimming.

local config = require("consolevim.config")
local sourcemap = require("consolevim.sourcemap")

local M = {}

local next_id = 0
local function gen_id()
  next_id = next_id + 1
  return next_id
end

local function initial_state()
  return {
    by_file = {}, -- file -> { [line] = { count, stale, first_ts, last_ts, last_delta_ms, entries = {} } }
    stream = {}, -- chronological list of normalized entries
    sessions = {}, -- session_id -> { id, source, cwd, pid, title, started_at }
    visible = true,
    workspace_root = (vim.uv or vim.loop).cwd() or vim.fn.getcwd(),
  }
end

M._state = initial_state()
M._subscribers = {}

function M.get()
  return M._state
end

---@param ws string
function M.set_workspace(ws)
  if type(ws) == "string" and ws ~= "" then
    M._state.workspace_root = ws:gsub("/$", "")
  end
end

---Subscribe to store updates `(topic, state)`. Returns unsubscribe function.
---@param fn fun(topic: string, state: table)
---@return fun()
function M.subscribe(fn)
  local key = "sub_" .. tostring(gen_id())
  M._subscribers[key] = fn
  return function()
    M._subscribers[key] = nil
  end
end

function M.notify(topic, payload)
  for _, fn in pairs(M._subscribers) do
    pcall(fn, topic, M._state, payload)
  end
end

local uv = vim.uv or vim.loop

local JS_TS_EXTS = {
  js = true,
  jsx = true,
  ts = true,
  tsx = true,
  mjs = true,
  cjs = true,
  astro = true,
  svelte = true,
  vue = true,
}

local INTERNAL_LITERAL_IGNORE = {
  server = true,
  client = true,
  ["[hmr] connected"] = true,
  ["[fast refresh] rebuilding"] = true,
}

local function file_exists(path)
  return type(path) == "string" and path ~= "" and uv.fs_stat(path) ~= nil
end

local function is_js_ts_path(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local ext = path:match("%.([%a%d]+)$")
  return ext ~= nil and JS_TS_EXTS[ext:lower()] == true
end

local function split_path_segments(path)
  local segs = {}
  for seg in tostring(path or ""):gmatch("[^/\\]+") do
    segs[#segs + 1] = seg
  end
  return segs
end

---Match an unresolved file path against loaded normal buffers by trailing path segments (2+ segments).
---@param raw_file string|nil
---@return string|nil
local function match_loaded_buffer_by_suffix(raw_file)
  if type(raw_file) ~= "string" or raw_file == "" or not is_js_ts_path(raw_file) then
    return nil
  end
  local raw_segs = split_path_segments(raw_file)
  if #raw_segs < 2 then
    return nil
  end
  local suffix2 = raw_segs[#raw_segs - 1] .. "/" .. raw_segs[#raw_segs]
  local suffix3 = #raw_segs >= 3 and (raw_segs[#raw_segs - 2] .. "/" .. suffix2) or nil

  local best = nil
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == "" then
      local bname = vim.api.nvim_buf_get_name(bufnr)
      if bname ~= "" and is_js_ts_path(bname) then
        local norm_b = uv.fs_realpath(bname) or bname
        if suffix3 and norm_b:sub(-#suffix3) == suffix3 then
          return norm_b
        elseif norm_b:sub(-#suffix2) == suffix2 then
          best = best or norm_b
        end
      end
    end
  end
  return best
end

---Extract candidate string literals from an event's args and preview for content matching.
---@param entry table
---@return string[]
local function extract_literal_candidates(entry)
  local seen = {}
  local out = {}

  local function push_str(s)
    if type(s) ~= "string" then
      return
    end
    local clean = s:gsub("^%s+", ""):gsub("%s+$", "")
    if #clean < 4 then
      return
    end
    local low = clean:lower()
    if INTERNAL_LITERAL_IGNORE[low] or low:find("background:", 1, true) or low:find("rgba(", 1, true) then
      return
    end
    if not seen[clean] then
      seen[clean] = true
      out[#out + 1] = clean
    end
  end

  for _, arg in ipairs(entry.args or {}) do
    if type(arg) == "table" and arg.type == "string" and type(arg.preview) == "string" then
      local ok, decoded = pcall(vim.json.decode, arg.preview)
      push_str(ok and decoded or arg.preview)
    end
  end

  if type(entry.preview) == "string" and entry.preview ~= "" then
    local p = entry.preview:gsub("^%%c%%s%%c%s*", ""):gsub("^Server%s+", "")
    push_str(p)
  end

  table.sort(out, function(a, b)
    return #a > #b
  end)
  return out
end

---Find the best matching `console.*(...)` line inside a buffer for an entry.
---@param bufnr number
---@param entry table
---@return number|nil line_1based
local function match_buffer_console_line(bufnr, entry)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return nil
  end
  local bname = vim.api.nvim_buf_get_name(bufnr)
  if not is_js_ts_path(bname) then
    return nil
  end

  local literals = extract_literal_candidates(entry)
  if #literals == 0 then
    return nil
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local best_line = nil
  local best_score = 0

  for i, line_text in ipairs(lines) do
    if line_text:find("console%.[%a_]+%s*%(") then
      local window_text = line_text
      if lines[i + 1] then
        window_text = window_text .. " " .. lines[i + 1]
      end
      for _, lit in ipairs(literals) do
        local found_quoted = window_text:find('"' .. lit .. '"', 1, true)
          or window_text:find("'" .. lit .. "'", 1, true)
          or window_text:find("`" .. lit, 1, true)
          or window_text:find(lit, 1, true)
        if found_quoted and #lit > best_score then
          best_score = #lit
          best_line = i
        end
      end
    end
  end

  return best_line
end

local function match_loaded_buffers(entry)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == "" then
      local matched_line = match_buffer_console_line(bufnr, entry)
      if matched_line then
        local bname = vim.api.nvim_buf_get_name(bufnr)
        local norm = uv.fs_realpath(bname) or bname
        return norm, matched_line
      end
    end
  end
  return nil, nil
end

local function add_to_bucket(entry, norm_file, line, max_hist)
  local fbucket = M._state.by_file[norm_file]
  if not fbucket then
    fbucket = {}
    M._state.by_file[norm_file] = fbucket
  end
  local lbucket = fbucket[line]
  if not lbucket then
    lbucket = {
      count = 0,
      stale = false,
      first_ts = entry.ts,
      last_ts = entry.ts,
      last_delta_ms = 0,
      entries = {},
    }
    fbucket[line] = lbucket
  else
    for _, existing in ipairs(lbucket.entries) do
      if existing.id == entry.id then
        return
      end
    end
    if lbucket.stale then
      lbucket.stale = false
    end
    local delta = math.max(0, math.floor((entry.ts - lbucket.last_ts) + 0.5))
    entry.delta_ms = delta
    lbucket.last_delta_ms = delta
  end

  lbucket.count = lbucket.count + 1
  lbucket.last_ts = entry.ts
  table.insert(lbucket.entries, entry)
  while #lbucket.entries > (max_hist or 50) do
    table.remove(lbucket.entries, 1)
  end
end

---Ingest a normalized protocol event into the store.
---@param event table
function M.ingest(event)
  if type(event) ~= "table" then
    return
  end

  local cfg = config.get()

  if event.type == "session_start" then
    local sid = event.session_id or "default"
    M._state.sessions[sid] = {
      id = sid,
      source = event.source or "node",
      cwd = event.cwd,
      pid = event.pid,
      title = event.title,
      started_at = event.ts,
    }
    if cfg.clear_on_restart then
      M.clear_all()
    elseif cfg.dim_on_restart then
      M.mark_all_stale()
    end
    M.notify("session", sid)
    return
  end

  if event.type == "clear" then
    if event.file then
      local norm = sourcemap.normalize_path(event.file, M._state.workspace_root)
      M.clear_file(norm or event.file)
    else
      M.clear_all()
    end
    return
  end

  local ws = M._state.workspace_root
  if event.session_id and M._state.sessions[event.session_id] and M._state.sessions[event.session_id].cwd then
    ws = M._state.sessions[event.session_id].cwd
  end

  local norm_file = sourcemap.normalize_path(event.file, ws)
  local line = event.line and math.max(1, math.floor(event.line)) or nil

  local entry = {
    id = gen_id(),
    session_id = event.session_id or "default",
    source = event.source or "node",
    level = event.level or "log",
    file = norm_file,
    raw_file = event.file,
    line = line,
    raw_line = line,
    col = event.col,
    preview = event.preview or "",
    args = event.args or {},
    stack = event.stack,
    name = event.name,
    message = event.message,
    ts = event.ts or (vim.uv.hrtime() / 1e6),
    delta_ms = nil,
    stale = false,
  }

  -- If the mapped file does not exist on disk (e.g. Next.js chunk or Server Component replay),
  -- try matching against loaded source buffers by suffix or console.* literal content.
  if not file_exists(norm_file) then
    local suffix_match = match_loaded_buffer_by_suffix(norm_file or event.file)
    if suffix_match then
      norm_file = suffix_match
      entry.file = norm_file
    else
      local matched_file, matched_line = match_loaded_buffers(entry)
      if matched_file and matched_line then
        norm_file = matched_file
        line = matched_line
        entry.file = matched_file
        entry.line = matched_line
        entry.matched_by_content = true
      end
    end
  end

  -- Add to global chronological stream
  table.insert(M._state.stream, entry)
  while #M._state.stream > (cfg.max_stream_entries or 1000) do
    table.remove(M._state.stream, 1)
  end

  -- Bucket by file + line when location is known
  if norm_file and line then
    add_to_bucket(entry, norm_file, line, cfg.max_history_per_line)
  end

  M.notify("log", norm_file)
end

---Retroactively match unmapped stream entries against a newly opened/focused buffer.
---@param bufnr number
function M.rematch_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) or vim.bo[bufnr].buftype ~= "" then
    return false
  end
  local bname = vim.api.nvim_buf_get_name(bufnr)
  if not is_js_ts_path(bname) then
    return false
  end
  local norm_b = uv.fs_realpath(bname) or bname
  local max_hist = config.get().max_history_per_line or 50
  local matched_any = false

  for _, entry in ipairs(M._state.stream) do
    if not file_exists(entry.file) then
      local by_suffix = match_loaded_buffer_by_suffix(entry.file or entry.raw_file)
      if by_suffix == norm_b and entry.line then
        entry.file = norm_b
        add_to_bucket(entry, norm_b, entry.line, max_hist)
        matched_any = true
      else
        local matched_line = match_buffer_console_line(bufnr, entry)
        if matched_line then
          entry.file = norm_b
          entry.line = matched_line
          entry.matched_by_content = true
          add_to_bucket(entry, norm_b, matched_line, max_hist)
          matched_any = true
        end
      end
    end
  end

  return matched_any
end

---Mark all entries in a file as stale (dimmed after edit).
---@param file string
function M.mark_file_stale(file)
  local norm = sourcemap.normalize_path(file, M._state.workspace_root) or file
  local fbucket = M._state.by_file[norm]
  if not fbucket then
    return
  end
  for _, lbucket in pairs(fbucket) do
    lbucket.stale = true
    for _, e in ipairs(lbucket.entries) do
      e.stale = true
    end
  end
  M.notify("stale", norm)
end

---Mark all buffered logs as stale (dimmed on app restart).
function M.mark_all_stale()
  for _, fbucket in pairs(M._state.by_file) do
    for _, lbucket in pairs(fbucket) do
      lbucket.stale = true
      for _, e in ipairs(lbucket.entries) do
        e.stale = true
      end
    end
  end
  for _, e in ipairs(M._state.stream) do
    e.stale = true
  end
  M.notify("stale")
end

---@param file string
---@param line number
function M.clear_line(file, line)
  local norm = sourcemap.normalize_path(file, M._state.workspace_root) or file
  local fbucket = M._state.by_file[norm]
  if not fbucket then
    return
  end
  fbucket[line] = nil
  if vim.tbl_isempty(fbucket) then
    M._state.by_file[norm] = nil
  end
  M.notify("clear", norm)
end

---@param file string
function M.clear_file(file)
  local norm = sourcemap.normalize_path(file, M._state.workspace_root) or file
  M._state.by_file[norm] = nil
  M.notify("clear", norm)
end

function M.clear_all()
  M._state.by_file = {}
  M._state.stream = {}
  M.notify("clear")
end

---@param file string
---@param line number
---@return table|nil
function M.get_line(file, line)
  local norm = sourcemap.normalize_path(file, M._state.workspace_root) or file
  local fbucket = M._state.by_file[norm]
  return fbucket and fbucket[line] or nil
end

---@param file string
---@return table<number, table>|nil
function M.get_file(file)
  local norm = sourcemap.normalize_path(file, M._state.workspace_root) or file
  return M._state.by_file[norm]
end

---Filter the chronological stream by `{ level?, source?, query? }`.
---@param filter? { level?: string, source?: string, query?: string }
---@return table[]
function M.query_stream(filter)
  filter = filter or {}
  local out = {}
  local q = filter.query and filter.query ~= "" and filter.query:lower() or nil

  for _, e in ipairs(M._state.stream) do
    local ok_lvl = (not filter.level or filter.level == "all" or e.level == filter.level)
    local ok_src = (not filter.source or filter.source == "all" or e.source == filter.source)
    local ok_q = true
    if q then
      local hay = ((e.preview or "") .. " " .. (e.file or "")):lower()
      ok_q = hay:find(q, 1, true) ~= nil
    end
    if ok_lvl and ok_src and ok_q then
      table.insert(out, e)
    end
  end
  return out
end

function M.toggle_visible()
  M._state.visible = not M._state.visible
  M.notify("visibility")
  return M._state.visible
end

function M.reset_all()
  M._state = initial_state()
  M.notify("reset")
end

return M
