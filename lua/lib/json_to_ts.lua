-- json_to_ts: JSON / object literal -> TypeScript types.
--
-- Reads strict JSON, JSONC (comments, trailing commas) and JS/Lua-ish object
-- literals with bare keys and single quotes:
--
--   {back_shiny: "asdfsadfsadfsd"}   ->   interface { back_shiny: string }
--
-- Inference rules:
--   string / number / boolean   -> string / number / boolean
--   null (or undefined)         -> null
--   object                      -> its own interface, named after its path
--   array                       -> T[], unknown[] when empty
--   array of objects            -> one interface with the merged shapes
--   array of mixed primitives   -> (number | string)[]
--   several samples merged      -> `string | null` when a field is null in one
--                                  sample and a string in another; keys missing
--                                  from a sample become optional (`name?: string`)
--
-- API:
--   require("lib.json_to_ts").convert(source, opts) -> string
--     source: JSON/object source string, or a Lua table
--     opts.name: root type name (default "Root", pascal cased)
--     opts.export: false to drop the `export` keyword
--
--   require("lib.json_to_ts").run(cmd_args) -> ok, err   (used by :JsonToTs)
--   require("lib.json_to_ts").show_in_split(text)        (scratch TS buffer)

local M = {}

-- ─────────────────────────────── parsing ───────────────────────────────—

-- Hidden key holding the source key order of a parsed object, so generated
-- interfaces follow the JSON order instead of Lua's hash order.
local ORDER = {}

-- Metatable tagging a parsed array, so that `[]` and `{}` stay distinguishable.
local ARRAY = { __json_array = true }

local WS = { [" "] = true, ["\t"] = true, ["\r"] = true, ["\n"] = true }
local LITERALS = { ["true"] = true, ["false"] = false, ["null"] = vim.NIL, ["undefined"] = vim.NIL }

local function line_col(src, pos)
  local line, col = 1, 1
  for i = 1, math.min(pos - 1, #src) do
    if src:sub(i, i) == "\n" then
      line, col = line + 1, 1
    else
      col = col + 1
    end
  end
  return line, col
end

local function parse_error(src, pos, msg)
  local line, col = line_col(src, pos)
  error(("json-to-ts: %s (line %d, column %d)"):format(msg, line, col), 0)
end

local function skip_filler(P)
  local src = P.src
  while P.pos <= #src do
    local ch = src:sub(P.pos, P.pos)
    if WS[ch] then
      P.pos = P.pos + 1
    elseif ch == "/" then
      local nxt = src:sub(P.pos + 1, P.pos + 1)
      if nxt == "/" then
        local nl = src:find("\n", P.pos, true)
        P.pos = nl and (nl + 1) or (#src + 1)
      elseif nxt == "*" then
        local close = src:find("*/", P.pos + 2, true)
        if not close then
          parse_error(src, P.pos, "unterminated block comment")
        end
        P.pos = close + 2
      else
        return
      end
    else
      return
    end
  end
end

local ESCAPES = {
  ['"'] = '"',
  ["'"] = "'",
  ["\\"] = "\\",
  ["/"] = "/",
  b = "\b",
  f = "\f",
  n = "\n",
  r = "\r",
  t = "\t",
}

local function parse_string(P)
  local src = P.src
  local quote = src:sub(P.pos, P.pos)
  P.pos = P.pos + 1
  local out = {}
  while true do
    if P.pos > #src then
      parse_error(src, P.pos, "unterminated string")
    end
    local ch = src:sub(P.pos, P.pos)
    if ch == quote then
      P.pos = P.pos + 1
      return table.concat(out)
    elseif ch == "\\" then
      local esc = src:sub(P.pos + 1, P.pos + 1)
      if esc == "u" then
        local hex = src:sub(P.pos + 2, P.pos + 5)
        local code = tonumber(hex, 16)
        if not code or #hex < 4 then
          parse_error(src, P.pos, "invalid unicode escape")
        end
        P.pos = P.pos + 6
        if code >= 0xD800 and code <= 0xDBFF and src:sub(P.pos, P.pos + 1) == "\\u" then
          local low = tonumber(src:sub(P.pos + 2, P.pos + 5), 16)
          if low and low >= 0xDC00 and low <= 0xDFFF then
            code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
            P.pos = P.pos + 6
          end
        end
        out[#out + 1] = vim.fn.nr2char(code)
      elseif ESCAPES[esc] then
        out[#out + 1] = ESCAPES[esc]
        P.pos = P.pos + 2
      else
        parse_error(src, P.pos, ("invalid escape sequence '\\%s'"):format(esc))
      end
    else
      out[#out + 1] = ch
      P.pos = P.pos + 1
    end
  end
end

local function parse_number(P)
  local src = P.src
  local i = P.pos
  if src:sub(i, i) == "-" then
    i = i + 1
  end
  local before = 0
  while src:sub(i, i):match("%d") do
    i, before = i + 1, before + 1
  end
  local after = 0
  if src:sub(i, i) == "." then
    i = i + 1
    while src:sub(i, i):match("%d") do
      i, after = i + 1, after + 1
    end
  end
  if before == 0 and after == 0 then
    parse_error(src, P.pos, "invalid number")
  end
  local exp = src:sub(i, i)
  if exp == "e" or exp == "E" then
    local j = i + 1
    local sign = src:sub(j, j)
    if sign == "+" or sign == "-" then
      j = j + 1
    end
    local digits = 0
    while src:sub(j, j):match("%d") do
      j, digits = j + 1, digits + 1
    end
    if digits > 0 then
      i = j
    end
  end
  local raw = src:sub(P.pos, i - 1)
  P.pos = i
  return tonumber(raw)
end

local function parse_bare_key(P)
  local src = P.src
  if not src:sub(P.pos, P.pos):match("[%a_$]") then
    parse_error(src, P.pos, "expected a property name")
  end
  local i = P.pos + 1
  while src:sub(i, i):match("[%w_$%.%-]") do
    i = i + 1
  end
  local name = src:sub(P.pos, i - 1)
  P.pos = i
  return name
end

local parse_value

local function parse_object(P)
  local src = P.src
  P.pos = P.pos + 1 -- {
  local obj, order = {}, {}
  while true do
    skip_filler(P)
    local ch = src:sub(P.pos, P.pos)
    if ch == "" then
      parse_error(src, P.pos, "unterminated object")
    end
    if ch == "}" then
      P.pos = P.pos + 1
      break
    end
    local key = (ch == '"' or ch == "'") and parse_string(P) or parse_bare_key(P)
    skip_filler(P)
    local sep = src:sub(P.pos, P.pos)
    if sep ~= ":" and sep ~= "=" then
      parse_error(src, P.pos, "expected ':' after the property name")
    end
    P.pos = P.pos + 1
    local value = parse_value(P)
    if obj[key] == nil then
      order[#order + 1] = key
    end
    obj[key] = value
    skip_filler(P)
    local nxt = src:sub(P.pos, P.pos)
    if nxt == "," then
      P.pos = P.pos + 1
    elseif nxt == "}" then
      P.pos = P.pos + 1
      break
    elseif nxt == "" then
      parse_error(src, P.pos, "unterminated object")
    else
      parse_error(src, P.pos, "expected ',' or '}'")
    end
  end
  obj[ORDER] = order
  return obj
end

local function parse_array(P)
  local src = P.src
  P.pos = P.pos + 1 -- [
  local list = setmetatable({}, ARRAY)
  while true do
    skip_filler(P)
    local ch = src:sub(P.pos, P.pos)
    if ch == "" then
      parse_error(src, P.pos, "unterminated array")
    end
    if ch == "]" then
      P.pos = P.pos + 1
      break
    end
    list[#list + 1] = parse_value(P)
    skip_filler(P)
    local nxt = src:sub(P.pos, P.pos)
    if nxt == "," then
      P.pos = P.pos + 1
    elseif nxt == "]" then
      P.pos = P.pos + 1
      break
    elseif nxt == "" then
      parse_error(src, P.pos, "unterminated array")
    else
      parse_error(src, P.pos, "expected ',' or ']'")
    end
  end
  return list
end

parse_value = function(P)
  skip_filler(P)
  local src = P.src
  local ch = src:sub(P.pos, P.pos)
  if ch == "" then
    parse_error(src, P.pos, "unexpected end of input")
  elseif ch == "{" then
    return parse_object(P)
  elseif ch == "[" then
    return parse_array(P)
  elseif ch == '"' or ch == "'" then
    return parse_string(P)
  elseif ch == "-" or ch:match("%d") then
    return parse_number(P)
  end
  for word, value in pairs(LITERALS) do
    if src:sub(P.pos, P.pos + #word - 1) == word then
      local after = src:sub(P.pos + #word, P.pos + #word)
      if after == "" or after:match("[%s,%]}%]:]") then
        P.pos = P.pos + #word
        return value
      end
    end
  end
  parse_error(src, P.pos, ("unexpected character '%s'"):format(ch))
end

--- Parse one or more JSON/object samples.
---@param src string
---@return table[] samples

-- Words that may wrap a pasted literal, as in `const raw = {...};`.
local PREFIX_WORDS = { export = true, declare = true, const = true, let = true, var = true }

--- Skip a leading declaration (`export const name = `, `let name = `, ...) so a
--- copied TypeScript statement converts as well as a bare literal.
---@param P table parser state
local function skip_declaration(P)
  local src = P.src
  local saw_word = false
  while true do
    skip_filler(P)
    local word = src:sub(P.pos, P.pos + 255):match("^([%a_$][%w_$]*)")
    if not word or not PREFIX_WORDS[word] then
      break
    end
    local after = src:sub(P.pos + #word, P.pos + #word)
    if not after:match("[%s=]") then
      break
    end
    P.pos = P.pos + #word
    saw_word = true
  end
  if not saw_word then
    return
  end
  skip_filler(P)
  local name = src:sub(P.pos, P.pos + 255):match("^([%a_$][%w_$]*)[ \t]*=")
  if name then
    P.pos = P.pos + #name
    skip_filler(P)
    if src:sub(P.pos, P.pos) == "=" then
      P.pos = P.pos + 1
    end
  end
end

function M.parse_samples(src)
  local P = { src = src, pos = 1 }
  local samples = {}
  while true do
    skip_declaration(P)
    skip_filler(P)
    if P.pos > #src then
      break
    end
    local ch = src:sub(P.pos, P.pos)
    if ch == "," or ch == ";" then
      P.pos = P.pos + 1
    else
      samples[#samples + 1] = parse_value(P)
    end
  end
  if #samples == 0 then
    error("json-to-ts: input is empty", 0)
  end
  return samples
end

-- ────────────────────────────── inference ──────────────────────────────—

local function is_array(value)
  if type(value) ~= "table" then
    return false
  end
  if getmetatable(value) == ARRAY then
    return true
  end
  local count = 0
  for key in pairs(value) do
    if key == ORDER or type(key) ~= "number" then
      return false
    end
    count = count + 1
  end
  return count > 0
end

--- Canonical, order-insensitive structural signature of an inferred type.
local function sig(t)
  if t.k == "object" then
    local parts = {}
    for _, field in ipairs(t.fields) do
      parts[#parts + 1] = field.name .. (field.optional and "?" or "") .. ":" .. sig(field.type)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif t.k == "array" then
    return sig(t.elem) .. "[]"
  elseif t.k == "union" then
    local parts = {}
    for _, member in ipairs(t.types) do
      parts[#parts + 1] = sig(member)
    end
    table.sort(parts)
    return table.concat(parts, "|")
  end
  return t.k
end

local function union_of(a, b)
  local list, seen = {}, {}
  local function push(t)
    if t.k == "union" then
      for _, member in ipairs(t.types) do
        push(member)
      end
      return
    end
    local key = sig(t)
    if not seen[key] then
      seen[key] = true
      list[#list + 1] = t
    end
  end
  push(a)
  push(b)
  if #list == 1 then
    return list[1]
  end
  return { k = "union", types = list }
end

local unify

local function merge_objects(a, b)
  local by_name, order = {}, {}
  local function add(field, tag)
    local entry = by_name[field.name]
    if not entry then
      entry = { name = field.name, type = field.type, optional = field.optional, seen = 0 }
      by_name[field.name] = entry
      order[#order + 1] = field.name
    else
      entry.type = unify(entry.type, field.type)
      entry.optional = entry.optional and field.optional
    end
    entry.seen = entry.seen + 1
    entry[tag] = true
  end
  for _, field in ipairs(a.fields) do
    add(field, "in_a")
  end
  for _, field in ipairs(b.fields) do
    add(field, "in_b")
  end
  local fields = {}
  for _, name in ipairs(order) do
    local entry = by_name[name]
    fields[#fields + 1] = {
      name = entry.name,
      type = entry.type,
      optional = entry.optional or not (entry.in_a and entry.in_b),
    }
  end
  return { k = "object", fields = fields }
end

unify = function(a, b)
  if sig(a) == sig(b) then
    return a
  end
  if a.k == "unknown" then
    return b
  end
  if b.k == "unknown" then
    return a
  end
  if a.k == "null" then
    return union_of(b, a)
  end
  if b.k == "null" then
    return union_of(a, b)
  end
  if a.k == "object" and b.k == "object" then
    return merge_objects(a, b)
  end
  if a.k == "array" and b.k == "array" then
    return { k = "array", elem = unify(a.elem, b.elem) }
  end
  return union_of(a, b)
end

local function infer(value)
  local kind = type(value)
  if kind == "string" then
    return { k = "string" }
  elseif kind == "number" then
    return { k = "number" }
  elseif kind == "boolean" then
    return { k = "boolean" }
  elseif value == nil or value == vim.NIL then
    return { k = "null" }
  elseif kind ~= "table" then
    return { k = "unknown" }
  end

  if is_array(value) then
    local elem
    for i = 1, #value do
      local current = infer(value[i])
      elem = elem and unify(elem, current) or current
    end
    return { k = "array", elem = elem or { k = "unknown" } }
  end

  local fields = {}
  local order = rawget(value, ORDER)
  if order then
    for _, name in ipairs(order) do
      fields[#fields + 1] = { name = name, type = infer(rawget(value, name)), optional = false }
    end
  else
    local pairs_list = {}
    for key, item in pairs(value) do
      pairs_list[#pairs_list + 1] = { name = tostring(key), value = item }
    end
    table.sort(pairs_list, function(a, b)
      return a.name < b.name
    end)
    for _, item in ipairs(pairs_list) do
      fields[#fields + 1] = { name = item.name, type = infer(item.value), optional = false }
    end
  end
  return { k = "object", fields = fields }
end

-- ─────────────────────────────── emitting ───────────────────────────────—

local PRIMITIVES = { string = true, number = true, boolean = true, null = true, unknown = true }

local function pascal(text)
  local parts = {}
  for part in tostring(text):gmatch("[%w$]+") do
    parts[#parts + 1] = part:sub(1, 1):upper() .. part:sub(2)
  end
  local name = table.concat(parts)
  if name == "" then
    return "Type"
  end
  if not name:match("^[%a_$]") then
    name = "Type" .. name
  end
  return name
end

local function quote_key(name)
  if name:match("^[%a_$][%w_$]*$") then
    return name
  end
  return '"' .. name:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n") .. '"'
end

local function unique_name(ctx, base)
  local name, i = base, 1
  while ctx.used[name] do
    i = i + 1
    name = base .. i
  end
  ctx.used[name] = true
  return name
end

--- Assign interface names depth first, so each interface is declared right
--- before the interfaces it references.
---@param ctx table emitter state
---@param t table inferred type
---@param desired string|nil preferred interface name
---@return string|nil name for object types
local function declare(ctx, t, desired)
  if t.k == "object" then
    if ctx.named[t] then
      return ctx.named[t]
    end
    local name = unique_name(ctx, pascal(desired or "Type"))
    ctx.named[t] = name
    ctx.interfaces[#ctx.interfaces + 1] = { name = name, type = t }
    for _, field in ipairs(t.fields) do
      declare(ctx, field.type, name .. pascal(field.name))
    end
    return name
  elseif t.k == "array" then
    declare(ctx, t.elem, desired)
  elseif t.k == "union" then
    for _, member in ipairs(t.types) do
      declare(ctx, member, desired)
    end
  end
  return nil
end

--- TypeScript text for an already declared type.
local function ts_type(ctx, t)
  if t.k == "object" then
    return ctx.named[t] or "unknown"
  elseif t.k == "array" then
    local elem = ts_type(ctx, t.elem)
    if t.elem.k == "union" then
      return "(" .. elem .. ")[]"
    end
    return elem .. "[]"
  elseif t.k == "union" then
    local parts = {}
    for _, member in ipairs(t.types) do
      parts[#parts + 1] = ts_type(ctx, member)
    end
    return table.concat(parts, " | ")
  elseif PRIMITIVES[t.k] then
    return t.k
  end
  return "unknown"
end

local function render_interface(ctx, entry, prefix)
  local lines = {}
  for _, field in ipairs(entry.type.fields) do
    lines[#lines + 1] = ("  %s%s: %s;"):format(quote_key(field.name), field.optional and "?" or "", ts_type(ctx, field.type))
  end
  if #lines == 0 then
    return prefix .. "interface " .. entry.name .. " {}"
  end
  return prefix .. "interface " .. entry.name .. " {\n" .. table.concat(lines, "\n") .. "\n}"
end

--- Render an inferred type as TypeScript source.
---@param root_type table
---@param root_name string
---@param opts table|nil { export: boolean }
---@return string
function M.emit(root_type, root_name, opts)
  opts = opts or {}
  local ctx = { interfaces = {}, named = {}, used = {} }
  local prefix = opts.export == false and "" or "export "
  local head

  if root_type.k == "object" then
    declare(ctx, root_type, root_name or "Root")
  else
    local name = unique_name(ctx, pascal(root_name or "Root"))
    declare(ctx, root_type, name .. "Item")
    head = ("%stype %s = %s;"):format(prefix, name, ts_type(ctx, root_type))
  end

  local blocks = {}
  if head then
    blocks[#blocks + 1] = head
  end
  for _, entry in ipairs(ctx.interfaces) do
    blocks[#blocks + 1] = render_interface(ctx, entry, prefix)
  end
  return table.concat(blocks, "\n\n")
end

-- ─────────────────────────────── public API ─────────────────────────────—

M.defaults = { export = true }

--- Convert JSON/object source (or a Lua table) into TypeScript types.
---@param input string|table
---@param opts table|nil { name: string, export: boolean }
---@return string
function M.convert(input, opts)
  opts = opts or {}
  local samples
  if type(input) == "string" then
    samples = M.parse_samples(input)
  elseif type(input) == "table" then
    samples = { input }
  else
    error("json-to-ts: input must be JSON/object source or a Lua table", 0)
  end

  local merged
  for _, sample in ipairs(samples) do
    local current = infer(sample)
    merged = merged and unify(merged, current) or current
  end

  local export = opts.export
  if export == nil then
    export = M.defaults.export
  end

  return M.emit(merged, opts.name or "Root", { export = export ~= false })
end

--- Best-effort root type name from the current buffer name.
---@param bufnr integer
---@return string
function M.buffer_name(bufnr)
  local filename = vim.api.nvim_buf_get_name(bufnr or 0)
  local base = filename ~= "" and vim.fn.fnamemodify(filename, ":t:r") or ""
  return base ~= "" and base or "Root"
end

--- Show generated types in a scratch typescript buffer.
---@param text string
---@return integer bufnr
function M.show_in_split(text)
  vim.cmd("botright new")
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(text, "\n", { plain = true }))
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].filetype = "typescript"
  return bufnr
end

local function read_register(name)
  local ok, value = pcall(vim.fn.getreg, name)
  if ok and type(value) == "string" then
    return value
  end
  return ""
end

--- Entry point for :JsonToTs.
--- With a range, the range is replaced in place; without one, the whole buffer
--- (or the clipboard when the buffer is empty) is converted into a split.
---@param cmd_args table nvim user command args (range, line1, line2, bang, args)
---@return boolean ok
---@return string|nil err
function M.run(cmd_args)
  local args = cmd_args or {}
  local name = (args.args and vim.trim(args.args) ~= "") and vim.trim(args.args) or M.buffer_name(0)
  local opts = { name = name }
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local range = args.range or 0

  local ok, err = pcall(function()
    if range > 0 then
      local start_line, end_line = args.line1, args.line2
      local source = table.concat(vim.list_slice(lines, start_line, end_line), "\n")
      local out = M.convert(source, opts)
      vim.api.nvim_buf_set_lines(0, start_line - 1, end_line, false, vim.split(out, "\n", { plain = true }))
      return
    end

    local source = table.concat(lines, "\n")
    if vim.trim(source) == "" then
      source = read_register("+")
      if vim.trim(source) == "" then
        error("json-to-ts: nothing to convert (buffer and clipboard are empty)", 0)
      end
    end

    local out = M.convert(source, opts)
    if args.bang then
      vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(out, "\n", { plain = true }))
    else
      M.show_in_split(out)
    end
  end)

  if not ok then
    return false, tostring(err)
  end
  return true
end

return M
