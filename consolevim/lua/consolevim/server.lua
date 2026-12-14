-- Embedded vim.uv NDJSON TCP server + atomic discovery file for consolevim.

local config = require("consolevim.config")
local protocol = require("consolevim.protocol")
local store = require("consolevim.store")

local M = {}

local uv = vim.uv or vim.loop
local tcp_server = nil
local bound_port = nil
local bound_host = nil
local clients = {}
local discovery_files = {}

local function workspace_hash(ws)
  local normalized = (ws or ""):gsub("/$", "")
  return vim.fn.sha256(normalized):sub(1, 16)
end

local function atomic_write_json(target, data)
  local dir = vim.fn.fnamemodify(target, ":h")
  vim.fn.mkdir(dir, "p")
  local encoded = vim.json.encode(data)
  local tmp = string.format("%s.tmp.%d.%d", target, uv.os_getpid(), uv.hrtime())
  local fd = uv.fs_open(tmp, "w", 420)
  if not fd then
    return false
  end
  local ok = uv.fs_write(fd, encoded, 0)
  uv.fs_close(fd)
  if not ok then
    pcall(uv.fs_unlink, tmp)
    return false
  end
  local renamed = uv.fs_rename(tmp, target)
  if not renamed then
    pcall(uv.fs_unlink, tmp)
    return false
  end
  return true
end

local function write_discovery_files(host, port, workspace)
  local dir = config.get().discovery_dir
  local payload = {
    host = host,
    port = port,
    workspace = workspace,
    pid = uv.os_getpid(),
    started_at = os.time(),
  }
  local ws_file = dir .. "/" .. workspace_hash(workspace) .. ".json"
  local latest_file = dir .. "/latest.json"
  discovery_files = {}
  if atomic_write_json(ws_file, payload) then
    table.insert(discovery_files, ws_file)
  end
  if atomic_write_json(latest_file, payload) then
    table.insert(discovery_files, latest_file)
  end
end

local function remove_discovery_files()
  for _, path in ipairs(discovery_files) do
    pcall(uv.fs_unlink, path)
  end
  discovery_files = {}
end

local function handle_client_chunk(client_state, chunk)
  client_state.buffer = client_state.buffer .. chunk
  while true do
    local nl = client_state.buffer:find("\n", 1, true)
    if not nl then
      break
    end
    local line = client_state.buffer:sub(1, nl - 1)
    client_state.buffer = client_state.buffer:sub(nl + 1)
    if line ~= "" then
      local ev = protocol.decode_line(line)
      if ev then
        vim.schedule(function()
          store.ingest(ev)
        end)
      end
    end
  end
end

---Start the embedded TCP NDJSON server (idempotent if already running).
---@param opts? { host?: string, port?: number, workspace?: string }
---@return boolean, string|nil
function M.start(opts)
  opts = opts or {}
  if tcp_server and not tcp_server:is_closing() then
    return true, nil
  end

  local cfg = config.get()
  local host = opts.host or cfg.host or "127.0.0.1"
  local port = opts.port ~= nil and opts.port or (cfg.port or 0)
  local ws = opts.workspace or uv.cwd() or vim.fn.getcwd()
  store.set_workspace(ws)

  local srv, err = uv.new_tcp()
  if not srv then
    return false, tostring(err)
  end

  local ok_bind, bind_err = srv:bind(host, port)
  if not ok_bind then
    pcall(function()
      srv:close()
    end)
    return false, tostring(bind_err)
  end

  local ok_listen, listen_err = srv:listen(128, function(err_accept)
    if err_accept then
      return
    end
    local client = uv.new_tcp()
    if not client then
      return
    end
    if not srv:accept(client) then
      client:close()
      return
    end
    local cstate = { socket = client, buffer = "" }
    clients[client] = cstate
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then
        clients[client] = nil
        if not client:is_closing() then
          client:close()
        end
        return
      end
      handle_client_chunk(cstate, chunk)
    end)
  end)

  if not ok_listen then
    pcall(function()
      srv:close()
    end)
    return false, tostring(listen_err)
  end

  local sockname = srv:getsockname()
  tcp_server = srv
  bound_host = sockname and sockname.ip or host
  bound_port = sockname and sockname.port or port

  write_discovery_files(bound_host, bound_port, ws)
  return true, nil
end

---Stop the server, close all clients, and remove discovery files.
function M.stop()
  for client, _ in pairs(clients) do
    clients[client] = nil
    if not client:is_closing() then
      pcall(function()
        client:close()
      end)
    end
  end
  if tcp_server and not tcp_server:is_closing() then
    pcall(function()
      tcp_server:close()
    end)
  end
  tcp_server = nil
  bound_port = nil
  bound_host = nil
  remove_discovery_files()
end

function M.is_running()
  return tcp_server ~= nil and not tcp_server:is_closing()
end

function M.address()
  if not M.is_running() then
    return nil
  end
  return { host = bound_host, port = bound_port }
end

function M.client_count()
  local n = 0
  for _ in pairs(clients) do
    n = n + 1
  end
  return n
end

return M
