-- Pure-Lua Base64 VLQ Source Map decoder and URL-to-workspace path normalizer.
-- Uses LuaJIT `bit.*` operations (Lua 5.1 compatible).

local bit = require("bit")

local M = {}

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_MAP = {}
for i = 1, #B64_CHARS do
  B64_MAP[B64_CHARS:sub(i, i)] = i - 1
end

local map_cache = {} -- map_path -> { mtime = number, parsed = table }

---Decode a single Base64 VLQ string segment into a list of signed integers.
---@param segment string
---@return number[]
function M.decode_vlq(segment)
  local values = {}
  local i = 1
  local len = #segment

  while i <= len do
    local result = 0
    local shift = 0
    local continuation = true

    while continuation and i <= len do
      local ch = segment:sub(i, i)
      i = i + 1
      local digit = B64_MAP[ch]
      if not digit then
        return values
      end
      continuation = bit.band(digit, 32) ~= 0
      local low5 = bit.band(digit, 31)
      result = bit.bor(result, bit.lshift(low5, shift))
      shift = shift + 5
    end

    local is_negative = bit.band(result, 1) == 1
    local magnitude = bit.rshift(result, 1)
    values[#values + 1] = is_negative and -magnitude or magnitude
  end

  return values
end

---Parse a Source Map v3 table into indexed line mappings.
---@param raw_map table
---@return table parsed_map
function M.parse_map(raw_map)
  local sources = raw_map.sources or {}
  local source_root = raw_map.sourceRoot or ""
  local resolved_sources = {}
  for i, src in ipairs(sources) do
    if source_root ~= "" and not src:match("^https?://") and src:sub(1, 1) ~= "/" then
      resolved_sources[i] = source_root:gsub("/$", "") .. "/" .. src
    else
      resolved_sources[i] = src
    end
  end

  local lines = {}
  local mappings = raw_map.mappings or ""

  local gen_line = 1
  local prev_source = 0
  local prev_orig_line = 0
  local prev_orig_col = 0
  local prev_name = 0

  local pos = 1
  local total_len = #mappings

  while pos <= total_len + 1 do
    local semi = mappings:find(";", pos, true)
    local line_str = semi and mappings:sub(pos, semi - 1) or mappings:sub(pos)
    local gen_col = 0
    local entries = {}

    if line_str ~= "" then
      for seg in line_str:gmatch("[^,]+") do
        local vals = M.decode_vlq(seg)
        if #vals >= 1 then
          gen_col = gen_col + vals[1]
          local entry = { gen_col = gen_col }
          if #vals >= 4 then
            prev_source = prev_source + vals[2]
            prev_orig_line = prev_orig_line + vals[3]
            prev_orig_col = prev_orig_col + vals[4]
            if #vals >= 5 then
              prev_name = prev_name + vals[5]
            end
            entry.source_idx = prev_source + 1 -- 1-based Lua index
            entry.orig_line = prev_orig_line + 1 -- 1-based line
            entry.orig_col = prev_orig_col -- 0-based col
          end
          entries[#entries + 1] = entry
        end
      end
    end

    lines[gen_line] = entries
    gen_line = gen_line + 1

    if not semi then
      break
    end
    pos = semi + 1
  end

  return {
    sources = resolved_sources,
    names = raw_map.names or {},
    lines = lines,
  }
end

---Resolve a generated 1-based line and 0-based column to original source location.
---@param parsed_map table
---@param gen_line number 1-based
---@param gen_col number 0-based
---@return { source: string, line: number, col: number }|nil
function M.original_position_for(parsed_map, gen_line, gen_col)
  local entries = parsed_map and parsed_map.lines and parsed_map.lines[gen_line]
  if not entries or #entries == 0 then
    return nil
  end

  -- Binary search for largest gen_col <= target
  local lo, hi = 1, #entries
  local match = nil
  while lo <= hi do
    local mid = math.floor((lo + hi) / 2)
    local e = entries[mid]
    if e.gen_col <= gen_col then
      match = e
      lo = mid + 1
    else
      hi = mid - 1
    end
  end

  match = match or entries[1]
  if not match or not match.source_idx then
    return nil
  end

  local src = parsed_map.sources[match.source_idx]
  if not src then
    return nil
  end

  return {
    source = src,
    line = match.orig_line,
    col = match.orig_col,
  }
end

---Decode a `data:application/json;base64,...` inline source map URI.
---@param uri string
---@return table|nil
function M.decode_inline_map(uri)
  local b64 = uri:match("^data:application/json[^,]*;base64,(.+)$")
  if not b64 then
    return nil
  end
  local decoded = vim.base64.decode(b64)
  local ok, raw = pcall(vim.json.decode, decoded)
  if not ok or type(raw) ~= "table" then
    return nil
  end
  return M.parse_map(raw)
end

---Load and cache a `.map` file from disk.
---@param map_path string
---@return table|nil
function M.load_map_file(map_path)
  local uv = vim.uv or vim.loop
  local st = uv.fs_stat(map_path)
  if not st then
    return nil
  end
  local mtime = st.mtime and st.mtime.sec or 0
  local cached = map_cache[map_path]
  if cached and cached.mtime == mtime then
    return cached.parsed
  end
  local lines = vim.fn.readfile(map_path)
  local ok, raw = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok or type(raw) ~= "table" then
    return nil
  end
  local parsed = M.parse_map(raw)
  map_cache[map_path] = { mtime = mtime, parsed = parsed }
  return parsed
end

local function url_decode(str)
  return (str:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

---Normalize URLs, webpack-internal paths, `/@fs/...` Vite paths, and `file://` URIs
---to a clean local file path relative to `workspace_root` when possible.
---@param raw_path string|nil
---@param workspace_root? string
---@return string|nil
function M.normalize_path(raw_path, workspace_root)
  if type(raw_path) ~= "string" or raw_path == "" then
    return nil
  end

  local p = raw_path
  -- Strip query/hash cache busters like `?t=12345` or `?v=abc`
  p = p:gsub("[?#].*$", "")
  p = url_decode(p)

  -- Strip file:// prefix
  if p:sub(1, 7) == "file://" then
    p = p:sub(8)
  end

  -- Strip Vite /@fs/ prefix -> absolute fs path
  if p:sub(1, 5) == "/@fs/" then
    p = "/" .. p:sub(6)
  end

  -- Strip webpack / turbopack internal schemes & Next.js route group prefixes
  p = p:gsub("^webpack%-internal:///[^/]+/%./", "")
  p = p:gsub("^webpack%-internal:///", "")
  p = p:gsub("^webpack://[^/]*/%./", "")
  p = p:gsub("^webpack://[^/]*/", "")
  p = p:gsub("^turbopack:///[^/]+/%./", "")
  p = p:gsub("^turbopack:///[^/]+/", "")
  p = p:gsub("^%([^)]+%)/%./", "")
  p = p:gsub("^%([^)]+%)/", "")
  p = p:gsub("^%[project%]/", "")
  p = p:gsub("^%[root%-of%-the%-server%]__?", "")

  -- Strip http(s)://host:port/ prefix -> workspace-relative path
  local http_rel = p:match("^https?://[^/]+/(.*)$")
  if http_rel then
    p = http_rel
  end

  p = p:gsub("^%./", "")
  while p:sub(1, 3) == "../" do
    p = p:sub(4)
  end

  local uv = vim.uv or vim.loop
  local ws = workspace_root and workspace_root:gsub("/$", "") or nil
  if ws and ws ~= "" and p:sub(1, 1) ~= "/" then
    local candidate = ws .. "/" .. p
    if uv.fs_stat(candidate) then
      p = candidate
    else
      local ws_base = vim.fn.fnamemodify(ws, ":t")
      if ws_base ~= "" and p:sub(1, #ws_base + 1) == ws_base .. "/" then
        local stripped = ws .. "/" .. p:sub(#ws_base + 2)
        if uv.fs_stat(stripped) then
          candidate = stripped
        end
      end
      p = candidate
    end
  end

  local real = uv.fs_realpath(p)
  return real or p
end

return M
