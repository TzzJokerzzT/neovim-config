-- Per-project configuration: `.project.json` is data, `.nvim.lua` is code.
--
-- Code is the risky half, so it only runs after an explicit trust decision tied
-- to the file's SHA-256. Changing one byte of the file invalidates the stored
-- hash and the prompt comes back. `deny` never executes anything, which is also
-- the default of the interactive prompt.
--
-- Reading a project never prompts on its own: only `apply()` can ask, and the
-- read-only helpers (`read_json`, `cached`) never do.

local M = {}

local function config()
  return require("projects.config").get()
end

---SHA-256 of the file content, the identity used for trust.
---@param content string
---@return string
function M.hash(content)
  return vim.fn.sha256(content)
end

local function read_file(path)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  return content
end

local function decode_json(path)
  local content = read_file(path)
  if not content or content == "" then
    return nil
  end
  local ok, decoded = pcall(vim.json.decode, content)
  if not ok or type(decoded) ~= "table" then
    return nil
  end
  return decoded
end

---Configured local files of `entry` that actually exist.
---@param entry table
---@return table { json: string|nil, lua: string|nil }
function M.candidates(entry)
  local names = config().local_config.files or {}
  local result = {}
  for _, name in ipairs(names) do
    local path = entry.path .. "/" .. name
    if vim.fn.filereadable(path) == 1 then
      if name:match("%.json$") then
        result.json = path
      else
        result.lua = path
      end
    end
  end
  return result
end

---Data-only settings of a project. Never executes anything.
---@param entry table
---@return table|nil
function M.read_json(entry)
  if not config().local_config.enabled then
    return nil
  end
  local paths = M.candidates(entry)
  if not paths.json then
    return nil
  end
  return decode_json(paths.json)
end

local cache = {}

---Settings produced by the last trusted `.nvim.lua` run for this project.
---@param entry table|string
---@return table|nil
function M.cached(entry)
  local path = type(entry) == "table" and entry.path or entry
  local hit = cache[require("projects.detect").canonical(path)]
  return hit and hit.settings or nil
end

function M.clear_cache()
  cache = {}
end

---Ask the user whether to run this project's Lua config. Deny is the default.
---@param entry table
---@param opts table|nil { confirm }
---@return string "once"|"always"|"deny"
function M.confirm(entry, opts)
  opts = opts or {}
  if type(opts.confirm) == "function" then
    local answer = opts.confirm(entry)
    if answer == "once" or answer == "always" then
      return answer
    end
    return "deny"
  end
  local choices = string.format(
    "Project config %s/.nvim.lua can run any code.\n\nTrust it?",
    entry.path
  )
  local answer = vim.fn.confirm(choices, "&Once\n&Always\n&Deny", 3)
  return ({ [1] = "once", [2] = "always", [3] = "deny" })[answer] or "deny"
end

local function execute(content, path)
  local environment = setmetatable({ vim = vim }, { __index = _G })
  local chunk, load_error = load(content, "@" .. path, "t", environment)
  if not chunk then
    vim.notify(string.format("[projects] cannot load %s: %s", path, load_error), vim.log.levels.ERROR)
    return nil
  end
  local ok, settings = pcall(chunk)
  if not ok then
    vim.notify(string.format("[projects] %s failed: %s", path, settings), vim.log.levels.ERROR)
    return nil
  end
  if type(settings) ~= "table" then
    settings = {}
  end
  return settings
end

---Read and (when trusted) run the project config.
---@param entry table
---@param opts table|nil { store, confirm, save, secure }
---@return table { json, lua, hash, pending }
function M.apply(entry, opts)
  opts = opts or {}
  local cfg = config()
  local result = {}

  if not cfg.local_config.enabled then
    return result
  end

  local paths = M.candidates(entry)
  if paths.json then
    result.json = decode_json(paths.json)
  end
  if not paths.lua then
    return result
  end

  local content = read_file(paths.lua)
  if not content then
    return result
  end
  result.hash = M.hash(content)

  local use_secure = opts.secure
  if use_secure == nil then
    use_secure = cfg.local_config.secure
  end
  if use_secure and vim.secure and vim.secure.read then
    local ok_secure, secure_content = pcall(vim.secure.read, paths.lua)
    if not ok_secure or type(secure_content) ~= "string" then
      result.pending = true
      return result
    end
    content = secure_content
  end

  local store = opts.store or require("projects.store").instance()
  local trusted = store:is_trusted(entry.path, result.hash)
  local persist = false
  local mode = cfg.local_config.trust

  if not trusted then
    if mode == "never" then
      result.pending = true
      return result
    elseif mode == "always" then
      trusted = true
    else
      local answer = M.confirm(entry, opts)
      if answer == "always" then
        trusted, persist = true, true
      elseif answer == "once" then
        trusted = true
      else
        result.pending = true
        return result
      end
    end
  end

  result.lua = execute(content, paths.lua)
  if result.lua then
    cache[require("projects.detect").canonical(entry.path)] = { hash = result.hash, settings = result.lua }
  end
  if persist and result.lua then
    store:set_trust(entry.path, result.hash)
    if opts.save ~= false then
      require("projects.store").persist(store)
    end
  end
  return result
end

return M
