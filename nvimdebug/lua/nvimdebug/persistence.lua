-- Atomic per-project persistence for breakpoints, watches, and exception filters.

local config = require("nvimdebug.config")

local M = {}

local function uv()
  return vim.uv or vim.loop
end

---Compute a stable short hash key for a workspace root.
---@param workspace_root string
---@return string
function M.project_key(workspace_root)
  local normalized = workspace_root:gsub("/$", "")
  return vim.fn.sha256(normalized):sub(1, 16)
end

---Return the JSON file path for a workspace.
---@param workspace_root string
---@return string
function M.state_path(workspace_root)
  local dir = config.get().persistence.dir
  return dir .. "/" .. M.project_key(workspace_root) .. ".json"
end

---Atomically write a Lua table as JSON via temp file + rename.
---@param target string
---@param data table
---@return boolean, string|nil
function M.atomic_write_json(target, data)
  local dir = vim.fn.fnamemodify(target, ":h")
  vim.fn.mkdir(dir, "p")

  local encoded = vim.json.encode(data)
  local tmp = string.format("%s.tmp.%d.%d", target, uv().os_getpid(), uv().hrtime())

  local fd, open_err = uv().fs_open(tmp, "w", 420) -- 0644
  if not fd then
    return false, open_err
  end

  local ok_write, write_err = uv().fs_write(fd, encoded, 0)
  uv().fs_close(fd)
  if not ok_write then
    pcall(uv().fs_unlink, tmp)
    return false, write_err
  end

  local ok_rename, rename_err = uv().fs_rename(tmp, target)
  if not ok_rename then
    pcall(uv().fs_unlink, tmp)
    return false, rename_err
  end

  return true, nil
end

---Save state snapshot for workspace_root.
---@param workspace_root string
---@param state_tbl table
---@return boolean, string|nil
function M.save(workspace_root, state_tbl)
  if not config.get().persistence.enabled or not workspace_root or workspace_root == "" then
    return false, "persistence disabled"
  end

  local watches = {}
  for _, w in ipairs(state_tbl.watches or {}) do
    table.insert(watches, w.expr)
  end

  local payload = {
    version = 1,
    workspace = workspace_root,
    breakpoints = state_tbl.breakpoints or {},
    watches = watches,
    exception_filters = state_tbl.exception_filters or {},
  }

  return M.atomic_write_json(M.state_path(workspace_root), payload)
end

---Load saved payload for workspace_root.
---@param workspace_root string
---@return table|nil
function M.load(workspace_root)
  if not config.get().persistence.enabled or not workspace_root or workspace_root == "" then
    return nil
  end
  local path = M.state_path(workspace_root)
  if not uv().fs_stat(path) then
    return nil
  end
  local lines = vim.fn.readfile(path)
  local ok, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok or type(data) ~= "table" then
    return nil
  end
  return data
end

---Apply persisted breakpoints, watches, and exception filters into state & dap_bridge.
---@param workspace_root string
---@param state_mod table
---@param dap_bridge table
---@return boolean
function M.apply(workspace_root, state_mod, dap_bridge)
  local data = M.load(workspace_root)
  if not data then
    return false
  end

  if type(data.watches) == "table" then
    for _, expr in ipairs(data.watches) do
      if type(expr) == "string" and expr ~= "" then
        state_mod.add_watch(expr)
      end
    end
  end

  if type(data.exception_filters) == "table" then
    local map = {}
    for _, ef in ipairs(data.exception_filters) do
      if ef.filter then
        map[ef.filter] = ef.enabled == true
      end
    end
    for _, ef in ipairs(state_mod.get().exception_filters) do
      if map[ef.filter] ~= nil then
        ef.enabled = map[ef.filter]
      end
    end
  end

  if type(data.breakpoints) == "table" then
    for filepath, list in pairs(data.breakpoints) do
      if type(list) == "table" then
        for _, bp in ipairs(list) do
          if bp.line then
            state_mod.upsert_breakpoint(filepath, bp.line, {
              enabled = bp.enabled ~= false,
              condition = bp.condition,
              hit_condition = bp.hit_condition,
              log_message = bp.log_message,
              verified = true,
            })
            if bp.enabled ~= false and dap_bridge and dap_bridge.sync_breakpoint_to_dap then
              dap_bridge.sync_breakpoint_to_dap(filepath, bp)
            end
          end
        end
      end
    end
  end

  state_mod.notify("breakpoints")
  return true
end

return M
