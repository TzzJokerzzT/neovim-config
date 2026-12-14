-- NDJSON protocol encoder/decoder and event normalizer for consolevim.

local M = {}

local VALID_TYPES = {
  session_start = true,
  log = true,
  error = true,
  clear = true,
}

local VALID_LEVELS = {
  log = true,
  info = true,
  warn = true,
  error = true,
  debug = true,
  dir = true,
  table = true,
  trace = true,
}

---Encode an event table as a single NDJSON line.
---@param event table
---@return string
function M.encode(event)
  return vim.json.encode(event) .. "\n"
end

---Decode and normalize a single NDJSON line into a validated event table.
---@param line string
---@return table|nil, string|nil
function M.decode_line(line)
  if type(line) ~= "string" then
    return nil, "expected string"
  end
  local trimmed = line:match("^%s*(.-)%s*$")
  if trimmed == "" then
    return nil, "empty line"
  end

  local ok, raw = pcall(vim.json.decode, trimmed)
  if not ok or type(raw) ~= "table" then
    return nil, "invalid json"
  end

  local etype = raw.type
  if not VALID_TYPES[etype] then
    return nil, "unknown event type: " .. tostring(etype)
  end

  local norm = {
    type = etype,
    session_id = raw.session_id and tostring(raw.session_id) or "default",
    source = raw.source and tostring(raw.source) or "node",
    ts = tonumber(raw.ts) or (vim.uv.hrtime() / 1e6),
  }

  if etype == "session_start" then
    norm.cwd = type(raw.cwd) == "string" and raw.cwd or nil
    norm.pid = tonumber(raw.pid)
    norm.title = type(raw.title) == "string" and raw.title or nil
    return norm, nil
  end

  if etype == "clear" then
    norm.file = type(raw.file) == "string" and raw.file or nil
    return norm, nil
  end

  -- log | error
  local lvl = raw.level and tostring(raw.level) or (etype == "error" and "error" or "log")
  if not VALID_LEVELS[lvl] then
    lvl = "log"
  end
  norm.level = lvl
  norm.file = type(raw.file) == "string" and raw.file or nil
  norm.line = tonumber(raw.line)
  norm.col = tonumber(raw.col)
  norm.preview = type(raw.preview) == "string" and raw.preview or tostring(raw.message or "")
  norm.args = type(raw.args) == "table" and raw.args or {}
  norm.stack = type(raw.stack) == "string" and raw.stack or nil
  norm.name = type(raw.name) == "string" and raw.name or nil
  norm.message = type(raw.message) == "string" and raw.message or nil

  return norm, nil
end

return M
