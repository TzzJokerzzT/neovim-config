-- VS Code .vscode/launch.json & .vscode/tasks.json loader, variable expansion,
-- envFile parser, compounds launcher, and zero-config integration.

local adapters = require("nvimdebug.adapters")
local jsonc = require("nvimdebug.jsonc")
local state = require("nvimdebug.state")

local M = {}

local ADAPTER_ALIASES = {
  node = "pwa-node",
  ["node-terminal"] = "pwa-node",
  chrome = "pwa-chrome",
  msedge = "pwa-msedge",
  lldb = "codelldb",
}

local function uv()
  return vim.uv or vim.loop
end

local function read_text(path)
  if not uv().fs_stat(path) then
    return nil
  end
  return table.concat(vim.fn.readfile(path), "\n")
end

---Find the nearest workspace root starting from a buffer or directory path.
---@param path_or_buf? string|number
---@return string
function M.find_workspace_root(path_or_buf)
  local start = nil
  if type(path_or_buf) == "number" then
    local name = vim.api.nvim_buf_get_name(path_or_buf)
    if name ~= "" then
      start = vim.fn.fnamemodify(name, ":p:h")
    end
  elseif type(path_or_buf) == "string" and path_or_buf ~= "" then
    local st = uv().fs_stat(path_or_buf)
    if st and st.type == "directory" then
      start = path_or_buf
    else
      start = vim.fn.fnamemodify(path_or_buf, ":p:h")
    end
  end
  if not start or start == "" then
    local buf_name = vim.api.nvim_buf_get_name(0)
    if buf_name ~= "" then
      start = vim.fn.fnamemodify(buf_name, ":p:h")
    else
      start = uv().cwd() or vim.fn.getcwd()
    end
  end

  local markers = { ".vscode", ".git", "package.json", "Cargo.toml" }
  local found = vim.fs.find(markers, { path = start, upward = true })[1]
  if found then
    return vim.fn.fnamemodify(found, ":h")
  end
  return uv().cwd() or vim.fn.getcwd()
end

---Build a variable substitution context for a workspace and optional file path.
---@param workspace_root string
---@param file_path? string
---@return table
function M.build_context(workspace_root, file_path)
  local file = file_path or vim.api.nvim_buf_get_name(0)
  if file == "" then
    file = workspace_root
  end
  local ws = workspace_root:gsub("/$", "")
  local basename = vim.fn.fnamemodify(file, ":t")
  local ext = vim.fn.fnamemodify(file, ":e")
  local rel = file
  if file:sub(1, #ws + 1) == ws .. "/" then
    rel = file:sub(#ws + 2)
  end
  return {
    workspaceFolder = ws,
    workspaceFolderBasename = vim.fn.fnamemodify(ws, ":t"),
    file = file,
    fileBasename = basename,
    fileBasenameNoExtension = vim.fn.fnamemodify(file, ":t:r"),
    fileDirname = vim.fn.fnamemodify(file, ":h"),
    fileExtname = ext ~= "" and ("." .. ext) or "",
    relativeFile = rel,
    cwd = uv().cwd() or ws,
  }
end

---Expand VS Code `${...}` placeholders in strings, lists, and nested tables.
---@param val any
---@param ctx table
---@param env_override? table
---@return any
function M.expand_vars(val, ctx, env_override)
  if type(val) == "string" then
    local replaced = val:gsub("%${([^}]+)}", function(token)
      if token:sub(1, 4) == "env:" then
        local env_key = token:sub(5)
        if env_override and env_override[env_key] ~= nil then
          return tostring(env_override[env_key])
        end
        return os.getenv(env_key) or ""
      end
      if ctx[token] ~= nil then
        return tostring(ctx[token])
      end
      return "${" .. token .. "}"
    end)
    return replaced
  elseif type(val) == "table" then
    local out = {}
    for k, v in pairs(val) do
      out[k] = M.expand_vars(v, ctx, env_override)
    end
    return out
  end
  return val
end

---Parse a `.env` file into a key-value table.
---@param path string
---@return table<string, string>
function M.parse_env_file(path)
  local out = {}
  local text = read_text(path)
  if not text then
    return out
  end
  for line in text:gmatch("[^\r\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
      trimmed = trimmed:gsub("^export%s+", "")
      local k, v = trimmed:match("^([%w_%.%-]+)%s*=%s*(.*)$")
      if k and v then
        if (v:sub(1, 1) == '"' and v:sub(-1) == '"') or (v:sub(1, 1) == "'" and v:sub(-1) == "'") then
          v = v:sub(2, -2)
        else
          -- Strip trailing inline comment for unquoted values
          v = v:gsub("%s+#.*$", ""):match("^(.-)%s*$")
        end
        out[k] = v
      end
    end
  end
  return out
end

---Load and decode `.vscode/launch.json`.
---@param workspace_root string
---@return { configurations: table[], compounds: table[] }|nil, string|nil
function M.load_launch_json(workspace_root)
  local path = workspace_root .. "/.vscode/launch.json"
  local text = read_text(path)
  if not text then
    return nil, nil
  end
  local decoded, err = jsonc.decode(text)
  if not decoded then
    return nil, err
  end
  local configs = {}
  for _, c in ipairs(decoded.configurations or {}) do
    c._source = "launch.json"
    table.insert(configs, c)
  end
  local compounds = {}
  for _, cp in ipairs(decoded.compounds or {}) do
    cp._source = "launch.json"
    table.insert(compounds, cp)
  end
  return { configurations = configs, compounds = compounds }, nil
end

---Load and decode `.vscode/tasks.json`.
---@param workspace_root string
---@return table[]
function M.load_tasks_json(workspace_root)
  local path = workspace_root .. "/.vscode/tasks.json"
  local text = read_text(path)
  if not text then
    return {}
  end
  local decoded = jsonc.decode(text)
  if not decoded or type(decoded.tasks) ~= "table" then
    return {}
  end
  return decoded.tasks
end

---Resolve a raw configuration: apply `envFile`, expand variables, normalize adapter type.
---@param raw_cfg table
---@param ctx table
---@return table
function M.resolve_config(raw_cfg, ctx)
  local cfg = vim.deepcopy(raw_cfg)
  cfg._source = nil

  -- Resolve envFile first so explicit `env` overrides it.
  local merged_env = {}
  if cfg.envFile then
    local env_path = M.expand_vars(cfg.envFile, ctx)
    if env_path:sub(1, 1) ~= "/" then
      env_path = ctx.workspaceFolder .. "/" .. env_path
    end
    merged_env = M.parse_env_file(env_path)
  end

  local expanded = M.expand_vars(cfg, ctx, merged_env)

  if type(expanded.env) == "table" then
    for k, v in pairs(expanded.env) do
      merged_env[k] = v
    end
  end
  if next(merged_env) ~= nil then
    expanded.env = merged_env
  end

  if expanded.type and ADAPTER_ALIASES[expanded.type] then
    expanded.type = ADAPTER_ALIASES[expanded.type]
  end

  return expanded
end

---Find a task definition in `.vscode/tasks.json` by label.
---@param task_name string
---@param workspace_root string
---@return table|nil
function M.find_task(task_name, workspace_root)
  local tasks = M.load_tasks_json(workspace_root)
  for _, t in ipairs(tasks) do
    if t.label == task_name then
      return t
    end
  end
  return nil
end

---Execute a named task (from `.vscode/tasks.json` or as a shell command).
---@param task_name string
---@param workspace_root string
---@param cb fun(ok: boolean, err?: string)
function M.run_task(task_name, workspace_root, cb)
  local ctx = M.build_context(workspace_root)
  local task = M.find_task(task_name, workspace_root)
  local cmd = nil
  local cwd = workspace_root
  local env = nil

  if task and task.command then
    local parts = { M.expand_vars(task.command, ctx) }
    for _, arg in ipairs(task.args or {}) do
      table.insert(parts, M.expand_vars(tostring(arg), ctx))
    end
    cmd = parts
    if task.options and task.options.cwd then
      cwd = M.expand_vars(task.options.cwd, ctx)
    end
    if task.options and task.options.env then
      env = M.expand_vars(task.options.env, ctx)
    end
  else
    cmd = { "sh", "-c", task_name }
  end

  state.append_output({
    category = "task",
    text = string.format("Running task '%s'...", task_name),
  })

  vim.system(cmd, { cwd = cwd, env = env, text = true }, function(res)
    vim.schedule(function()
      if res.stdout and res.stdout ~= "" then
        state.append_output({ category = "task", text = res.stdout })
      end
      if res.stderr and res.stderr ~= "" then
        state.append_output({ category = "stderr", text = res.stderr })
      end
      if res.code == 0 then
        cb(true)
      else
        cb(false, string.format("Task '%s' exited with code %d", task_name, res.code))
      end
    end)
  end)
end

---Merge `.vscode/launch.json` items with zero-config detected configs.
---@param workspace_root string
---@param bufnr? number
---@return { items: table[], launch_err: string|nil }
function M.list_configurations(workspace_root, bufnr)
  local file_path = bufnr and vim.api.nvim_buf_get_name(bufnr) or vim.api.nvim_buf_get_name(0)
  local from_file, err = M.load_launch_json(workspace_root)
  local detected = adapters.detect_configs(workspace_root, file_path)

  local items = {}
  local seen = {}

  if from_file then
    for _, cp in ipairs(from_file.compounds) do
      table.insert(items, { kind = "compound", label = cp.name, source = "launch.json", item = cp })
      seen["compound:" .. cp.name] = true
    end
    for _, cfg in ipairs(from_file.configurations) do
      table.insert(items, { kind = "config", label = cfg.name, source = "launch.json", item = cfg })
      seen["config:" .. cfg.name] = true
    end
  end

  for _, cp in ipairs(detected.compounds) do
    if not seen["compound:" .. cp.name] then
      table.insert(items, { kind = "compound", label = cp.name, source = "detected", item = cp })
    end
  end
  for _, cfg in ipairs(detected.configurations) do
    if not seen["config:" .. cfg.name] then
      table.insert(items, { kind = "config", label = cfg.name, source = "detected", item = cfg })
    end
  end

  return { items = items, launch_err = err }
end

---Scaffold a starter `.vscode/launch.json` tailored to the current workspace.
---@param workspace_root string
---@return string path
function M.scaffold_launch_json(workspace_root)
  local vscode_dir = workspace_root .. "/.vscode"
  vim.fn.mkdir(vscode_dir, "p")
  local target = vscode_dir .. "/launch.json"

  local detected = adapters.detect_configs(workspace_root, vim.api.nvim_buf_get_name(0))
  local clean_configs = {}
  for _, c in ipairs(detected.configurations) do
    local copy = vim.deepcopy(c)
    copy._source = nil
    if type(copy.program) == "function" then
      copy.program = "${workspaceFolder}/target/debug/tests"
    end
    table.insert(clean_configs, copy)
  end

  local clean_compounds = {}
  for _, cp in ipairs(detected.compounds) do
    local copy = vim.deepcopy(cp)
    copy._source = nil
    table.insert(clean_compounds, copy)
  end

  local payload = {
    version = "0.2.0",
    configurations = clean_configs,
  }
  if #clean_compounds > 0 then
    payload.compounds = clean_compounds
  end

  local encoded = vim.json.encode(payload)
  -- Format with jq/python if available, else write compact JSON cleanly
  if vim.fn.executable("jq") == 1 then
    local out = vim.fn.system({ "jq", "." }, encoded)
    if vim.v.shell_error == 0 and out ~= "" then
      encoded = out
    end
  end

  vim.fn.writefile(vim.split(encoded, "\n", { plain = true }), target)
  vim.cmd("edit " .. vim.fn.fnameescape(target))
  vim.notify("Created " .. target, vim.log.levels.INFO)
  return target
end

---Run a single resolved configuration (with preLaunchTask / postDebugTask).
---@param raw_cfg table
---@param opts? { workspace_root?: string, compound_group?: string, dap_bridge?: table }
function M.run_configuration(raw_cfg, opts)
  opts = opts or {}
  local ws = opts.workspace_root or M.find_workspace_root()
  local ctx = M.build_context(ws)
  local resolved = M.resolve_config(raw_cfg, ctx)

  local bridge = opts.dap_bridge or require("nvimdebug.dap_bridge")
  local function launch_now()
    bridge.run(resolved, {
      workspace_root = ws,
      compound_group = opts.compound_group,
      post_debug_task = resolved.postDebugTask,
    })
  end

  if resolved.preLaunchTask and resolved.preLaunchTask ~= "" then
    M.run_task(resolved.preLaunchTask, ws, function(ok, err)
      if not ok then
        vim.notify("nvimdebug preLaunchTask failed: " .. tostring(err), vim.log.levels.ERROR)
        return
      end
      launch_now()
    end)
  else
    launch_now()
  end
end

---Run a compound configuration (multiple configs grouped together).
---@param compound table
---@param all_items table[]
---@param workspace_root string
function M.run_compound(compound, all_items, workspace_root)
  local by_name = {}
  for _, entry in ipairs(all_items) do
    if entry.kind == "config" then
      by_name[entry.item.name] = entry.item
    end
  end

  local group_id = string.format("compound:%s:%d", compound.name, os.time())
  for _, name in ipairs(compound.configurations or {}) do
    local cfg = by_name[name]
    if cfg then
      M.run_configuration(cfg, {
        workspace_root = workspace_root,
        compound_group = compound.stopAll and group_id or nil,
      })
    else
      vim.notify(string.format("nvimdebug: compound member '%s' not found", name), vim.log.levels.WARN)
    end
  end
end

---Open a picker for all launch.json + auto-detected configurations.
---@param cb? fun(selected: table)
function M.pick_and_run(cb)
  local ws = M.find_workspace_root()
  local listed = M.list_configurations(ws, 0)
  if listed.launch_err then
    vim.notify("launch.json parse error: " .. listed.launch_err, vim.log.levels.WARN)
  end

  local choices = vim.deepcopy(listed.items)
  table.insert(choices, {
    kind = "scaffold",
    label = "Create .vscode/launch.json template",
    source = "action",
  })

  vim.ui.select(choices, {
    prompt = "nvimdebug — Select Launch Configuration:",
    format_item = function(item)
      if item.kind == "compound" then
        return string.format("[Compound] %s (%s)", item.label, item.source)
      elseif item.kind == "scaffold" then
        return "[+] " .. item.label
      end
      return string.format("%s (%s)", item.label, item.source)
    end,
  }, function(choice)
    if not choice then
      return
    end
    if cb then
      cb(choice)
      return
    end
    if choice.kind == "scaffold" then
      M.scaffold_launch_json(ws)
    elseif choice.kind == "compound" then
      M.run_compound(choice.item, listed.items, ws)
    else
      M.run_configuration(choice.item, { workspace_root = ws })
    end
  end)
end

return M
