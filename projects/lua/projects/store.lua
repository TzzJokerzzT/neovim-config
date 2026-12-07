-- Persistent registry: one JSON file under `stdpath("data")`, written
-- atomically (temporary file in the same directory + fsync + rename).
--
-- A store instance owns its own path and clock, so specs can use throwaway
-- files and a deterministic clock. Mutators change memory only; `save()` is the
-- single durable step, which keeps a caller free to batch several updates.

local M = {}

local Store = {}
Store.__index = Store

local VERSION = 1
local write_counter = 0

---@param path string
---@return string
function M.canonical(path)
  return require("projects.detect").canonical(path)
end

local function basename(path)
  local name = vim.fn.fnamemodify(path, ":t")
  if name == "" or name == nil then
    return path
  end
  return name
end

local function sorted_unique(list)
  local seen, result = {}, {}
  for _, value in ipairs(list or {}) do
    if type(value) == "string" and not seen[value] then
      seen[value] = true
      result[#result + 1] = value
    end
  end
  table.sort(result)
  return result
end

local function normalize_entry(entry)
  entry.path = M.canonical(entry.path)
  entry.name = entry.name or basename(entry.path)
  entry.opens = tonumber(entry.opens) or 0
  entry.first_access = tonumber(entry.first_access) or 0
  entry.last_access = tonumber(entry.last_access) or 0
  entry.pinned = entry.pinned == true
  entry.tags = sorted_unique(entry.tags)
  entry.notes = entry.notes or ""
  entry.files = sorted_unique(entry.files)
  entry.todos = type(entry.todos) == "table" and entry.todos or {}
  for _, todo in ipairs(entry.todos) do
    todo.done = todo.done == true
  end
  entry.trust = type(entry.trust) == "table" and entry.trust or nil
  entry.meta = type(entry.meta) == "table" and entry.meta or {}
  return entry
end

---@param opts table|nil { path, now }
function M.new(opts)
  opts = opts or {}
  local path = opts.path or require("projects.config").get().store_path
  return setmetatable({
    path = path,
    now = opts.now or os.time,
    projects = {},
    version = VERSION,
    load_error = nil,
    save_error = nil,
  }, Store)
end

function Store:load()
  self.projects = {}
  self.load_error = nil
  local fd = io.open(self.path, "r")
  if not fd then
    return self
  end
  local content = fd:read("*a")
  fd:close()
  if not content or content == "" then
    return self
  end
  local ok, decoded = pcall(vim.json.decode, content)
  if not ok or type(decoded) ~= "table" or type(decoded.projects) ~= "table" then
    self.load_error = string.format("invalid JSON in %s", self.path)
    return self
  end
  for key, entry in pairs(decoded.projects) do
    if type(entry) == "table" then
      entry.path = entry.path or key
      local normalized = normalize_entry(entry)
      self.projects[normalized.path] = normalized
    end
  end
  return self
end

function Store:encode()
  local payload = { version = self.version, projects = self.projects }
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then
    return nil, "cannot encode the store: " .. tostring(encoded)
  end
  return encoded
end

---Atomic write: temporary file in the same directory, fsync, then rename.
---@return boolean ok
function Store:save()
  local dir = vim.fn.fnamemodify(self.path, ":h")
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end
  local encoded, encode_error = self:encode()
  if not encoded then
    self.save_error = encode_error
    return false
  end

  write_counter = write_counter + 1
  local tmp = string.format("%s.tmp.%d.%d", self.path, vim.fn.getpid(), write_counter)
  local fd, open_error = vim.uv.fs_open(tmp, "w", 420)
  if not fd then
    self.save_error = string.format("cannot create the temporary file %s: %s", tmp, tostring(open_error))
    return false
  end
  local offset, write_error = 0, nil
  while offset < #encoded do
    local written, err = vim.uv.fs_write(fd, encoded:sub(offset + 1), offset)
    if not written or written <= 0 then
      write_error = err or "short write"
      break
    end
    offset = offset + written
  end
  if offset < #encoded then
    pcall(vim.uv.fs_close, fd)
    os.remove(tmp)
    self.save_error = string.format("cannot write the temporary file %s: %s", tmp, tostring(write_error))
    return false
  end
  -- fsync before the rename: the renamed file must not be a hole after a crash.
  pcall(vim.uv.fs_fsync, fd)
  pcall(vim.uv.fs_close, fd)

  local renamed, rename_error = vim.uv.fs_rename(tmp, self.path)
  if not renamed then
    os.remove(tmp)
    self.save_error = string.format("cannot publish %s: %s", self.path, tostring(rename_error))
    return false
  end

  self.save_error = nil
  return true
end

function Store:get(path)
  return self.projects[M.canonical(path)]
end

local function comparator(a, b)
  if a.pinned ~= b.pinned then
    return a.pinned
  end
  if a.last_access ~= b.last_access then
    return a.last_access > b.last_access
  end
  return a.name < b.name
end

---All entries, pinned first then most recently used.
---@param opts table|nil { tag, query, pinned }
---@return table[]
function Store:all(opts)
  opts = opts or {}
  local result = {}
  local query = opts.query and opts.query:lower() or nil
  for _, entry in pairs(self.projects) do
    local keep = true
    if opts.tag and not vim.tbl_contains(entry.tags, opts.tag) then
      keep = false
    end
    if opts.pinned and not entry.pinned then
      keep = false
    end
    if keep and query then
      local haystack = string.format("%s %s %s", entry.name, entry.path, table.concat(entry.tags, " ")):lower()
      if not haystack:find(query, 1, true) then
        keep = false
      end
    end
    if keep then
      result[#result + 1] = entry
    end
  end
  table.sort(result, comparator)
  return result
end

function Store:filter(opts)
  return self:all(opts)
end

---Register a project or update its metadata. Never increments `opens`.
---@param path string|table
---@param meta table|nil
function Store:upsert(path, meta)
  if type(path) == "table" then
    meta = path
    path = path.path
  end
  if type(path) ~= "string" or path == "" then
    error("[projects] upsert requires a path", 0)
  end
  local canonical = M.canonical(path)
  local entry = self.projects[canonical]
  if not entry then
    local now = self.now()
    entry = {
      path = canonical,
      name = (meta and meta.name) or basename(canonical),
      first_access = now,
      last_access = now,
      opens = 0,
      pinned = false,
      tags = {},
      notes = "",
      todos = {},
      files = {},
      meta = {},
    }
    self.projects[canonical] = entry
  elseif meta and meta.name then
    entry.name = meta.name
  end
  if meta then
    for key, value in pairs(meta) do
      if key ~= "path" then
        entry[key] = value
      end
    end
  end
  return normalize_entry(entry)
end

---Count one open: increments `opens` and stamps `last_access`.
function Store:touch(path)
  local entry = self:upsert(path)
  entry.opens = entry.opens + 1
  entry.last_access = self.now()
  return entry
end

function Store:remove(path)
  local canonical = M.canonical(path)
  if not self.projects[canonical] then
    return false
  end
  self.projects[canonical] = nil
  return true
end

function Store:rename(path, name)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  entry.name = name
  return entry
end

function Store:set_pinned(path, pinned)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  entry.pinned = pinned == true
  return entry
end

function Store:toggle_pinned(path)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  entry.pinned = not entry.pinned
  return entry
end

function Store:add_tag(path, tag)
  local entry = self:get(path)
  if not entry or type(tag) ~= "string" or tag == "" then
    return nil
  end
  entry.tags = sorted_unique(vim.list_extend(entry.tags or {}, { tag }))
  return entry
end

function Store:remove_tag(path, tag)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  local kept = {}
  for _, value in ipairs(entry.tags or {}) do
    if value ~= tag then
      kept[#kept + 1] = value
    end
  end
  entry.tags = kept
  return entry
end

function Store:set_note(path, notes)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  entry.notes = notes or ""
  return entry
end

function Store:add_todo(path, text)
  local entry = self:get(path)
  if not entry or type(text) ~= "string" or text == "" then
    return nil
  end
  entry.todos = entry.todos or {}
  entry.todos[#entry.todos + 1] = { text = text, done = false, created = self.now() }
  return entry.todos[#entry.todos]
end

function Store:toggle_todo(path, index)
  local entry = self:get(path)
  if not entry or not entry.todos or not entry.todos[index] then
    return nil
  end
  entry.todos[index].done = not entry.todos[index].done
  return entry.todos[index]
end

function Store:remove_todo(path, index)
  local entry = self:get(path)
  if not entry or not entry.todos or not entry.todos[index] then
    return nil
  end
  local removed = table.remove(entry.todos, index)
  return removed
end

local function relative_to(entry, file)
  local root = entry.path
  if file:sub(1, 1) ~= "/" then
    return (file:gsub("^%./", ""))
  end
  local canonical = M.canonical(file)
  if canonical:sub(1, #root + 1) == root .. "/" then
    return canonical:sub(#root + 2)
  end
  return canonical
end

function Store:add_file(path, file)
  local entry = self:get(path)
  if not entry or type(file) ~= "string" or file == "" then
    return nil
  end
  entry.files = sorted_unique(vim.list_extend(entry.files or {}, { relative_to(entry, file) }))
  return entry.files
end

function Store:remove_file(path, file)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  local target = relative_to(entry, file)
  local kept = {}
  for _, value in ipairs(entry.files or {}) do
    if value ~= target then
      kept[#kept + 1] = value
    end
  end
  entry.files = kept
  return entry.files
end

function Store:set_trust(path, hash)
  local entry = self:get(path)
  if not entry then
    return nil
  end
  entry.trust = { hash = hash, at = self.now() }
  return entry.trust
end

function Store:is_trusted(path, hash)
  local entry = self:get(path)
  return entry ~= nil and entry.trust ~= nil and entry.trust.hash == hash
end

function Store:clear_trust(path)
  local entry = self:get(path)
  if entry then
    entry.trust = nil
  end
  return entry
end

---Canonical registry used by the plugin (one instance, loaded on demand).
local instance

---@return table
function M.instance()
  if not instance then
    local config = require("projects.config").get()
    instance = M.new({ path = config.store_path }):load()
  end
  return instance
end

function M.reset()
  instance = nil
end

---Save a store and report a failure instead of losing it silently.
---@param target table|nil store instance (defaults to the registry)
---@return boolean
function M.persist(target)
  local target_store = target or M.instance()
  if target_store:save() then
    return true
  end
  vim.notify(
    string.format("[projects] cannot save %s: %s", target_store.path, tostring(target_store.save_error)),
    vim.log.levels.ERROR
  )
  return false
end

return M
