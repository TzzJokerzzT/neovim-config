-- Managed runner for Node/Bun scripts and Chromium/Brave CDP browser bridging.

local config = require("consolevim.config")
local server = require("consolevim.server")
local store = require("consolevim.store")

local M = {}

local active_jobs = {} -- id -> { job_id, label, kind }
local plugin_root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

local function preload_path()
  return plugin_root .. "/runtime/preload.cjs"
end

local function cdp_bridge_path()
  return plugin_root .. "/runtime/cdp-bridge.mjs"
end

local function detect_browser()
  local pref = config.get().cdp.browser
  if pref and pref ~= "auto" and vim.fn.executable(pref) == 1 then
    return pref
  end
  for _, bin in ipairs({ "chromium", "brave", "google-chrome", "google-chrome-stable" }) do
    if vim.fn.executable(bin) == 1 then
      return bin
    end
  end
  return nil
end

local function read_package_scripts(ws)
  local pkg_path = ws .. "/package.json"
  if not (vim.uv or vim.loop).fs_stat(pkg_path) then
    return nil, "npm"
  end
  local ok, pkg = pcall(vim.json.decode, table.concat(vim.fn.readfile(pkg_path), "\n"))
  if not ok or type(pkg) ~= "table" then
    return nil, "npm"
  end
  local pm = "npm"
  local uv = vim.uv or vim.loop
  if uv.fs_stat(ws .. "/bun.lock") or uv.fs_stat(ws .. "/bun.lockb") then
    pm = "bun"
  elseif uv.fs_stat(ws .. "/pnpm-lock.yaml") then
    pm = "pnpm"
  elseif uv.fs_stat(ws .. "/yarn.lock") then
    pm = "yarn"
  end
  return type(pkg.scripts) == "table" and pkg.scripts or {}, pm
end

local function active_workspace(opts)
  if opts and opts.workspace and opts.workspace ~= "" then
    return opts.workspace
  end
  local ws = (vim.uv or vim.loop).cwd() or vim.fn.getcwd()
  store.set_workspace(ws)
  return ws
end

---Spawn a Node/Bun command with consolevim preload injected.
---@param cmd_str string
---@param opts? { workspace?: string }
function M.run_command(cmd_str, opts)
  opts = opts or {}
  local ws = active_workspace(opts)
  local ok, err = server.start({ workspace = ws })
  if not ok then
    vim.notify("consolevim server failed: " .. tostring(err), vim.log.levels.ERROR)
    return
  end

  local addr = server.address()
  local preload = preload_path()
  local env = vim.fn.environ()
  env.CONSOLEVIM_HOST = addr.host
  env.CONSOLEVIM_PORT = tostring(addr.port)
  env.CONSOLEVIM_WORKSPACE = ws
  local prev_node_opts = env.NODE_OPTIONS or ""
  env.NODE_OPTIONS = (prev_node_opts ~= "" and (prev_node_opts .. " ") or "")
    .. "--enable-source-maps --require "
    .. preload

  -- If the command starts with `bun`, inject `--preload <preload>` directly so Bun executes it.
  local trimmed = cmd_str:match("^%s*(.-)%s*$")
  local final_cmd = trimmed
  if trimmed:match("^bun%s+") then
    final_cmd = trimmed:gsub("^bun%s+", string.format("bun --preload %s ", vim.fn.shellescape(preload)), 1)
  elseif trimmed == "bun" then
    final_cmd = "bun --preload " .. vim.fn.shellescape(preload)
  end

  local prev_win = vim.api.nvim_get_current_win()
  vim.cmd("botright 10split")
  local term_win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(term_win, buf)

  local job_id = vim.fn.termopen({ "sh", "-c", final_cmd }, {
    cwd = ws,
    env = env,
    on_exit = function(jid)
      active_jobs[jid] = nil
    end,
  })

  if job_id > 0 then
    active_jobs[job_id] = { job_id = job_id, label = trimmed, kind = "runner" }
  end
  if vim.api.nvim_win_is_valid(prev_win) then
    vim.api.nvim_set_current_win(prev_win)
  end
end

---Interactive picker for package.json scripts, current JS/TS file, or custom command.
---@param cmd_arg? string
function M.run_picker(cmd_arg)
  if cmd_arg and cmd_arg ~= "" then
    M.run_command(cmd_arg)
    return
  end

  local ws = active_workspace()
  local scripts, pm = read_package_scripts(ws)
  local choices = {}

  local cur = vim.api.nvim_buf_get_name(0)
  if cur ~= "" and cur:match("%.[jt]sx?$") then
    local runner = vim.fn.executable("bun") == 1 and "bun" or "node"
    table.insert(choices, {
      label = string.format("Run current file (%s %s)", runner, vim.fn.fnamemodify(cur, ":.")),
      cmd = string.format("%s %s", runner, vim.fn.shellescape(cur)),
    })
  end

  if scripts then
    local names = vim.tbl_keys(scripts)
    table.sort(names)
    for _, name in ipairs(names) do
      local cmd = pm == "bun" and ("bun run " .. name) or (pm .. " run " .. name)
      table.insert(choices, {
        label = string.format("%s (%s)", cmd, scripts[name]),
        cmd = cmd,
      })
    end
  end

  table.insert(choices, { label = "Custom command...", cmd = nil })

  vim.ui.select(choices, {
    prompt = "consolevim — Run with live console capture:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if not choice then
      return
    end
    if choice.cmd then
      M.run_command(choice.cmd, { workspace = ws })
    else
      vim.ui.input({ prompt = "Command: " }, function(input)
        if input and input ~= "" then
          M.run_command(input, { workspace = ws })
        end
      end)
    end
  end)
end

local function is_cdp_reachable(host, port)
  local out = vim.fn.system({
    "node",
    "-e",
    string.format(
      'fetch("http://%s:%d/json/version").then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))',
      host,
      port
    ),
  })
  local _ = out
  return vim.v.shell_error == 0
end

local function spawn_cdp_bridge(cdp_host, cdp_port, ws)
  local addr = server.address()
  local bridge_cmd = {
    "node",
    cdp_bridge_path(),
    "--cdp-host",
    cdp_host,
    "--cdp-port",
    tostring(cdp_port),
    "--cv-host",
    addr.host,
    "--cv-port",
    tostring(addr.port),
    "--workspace",
    ws,
  }
  local jid = vim.fn.jobstart(bridge_cmd, {
    cwd = ws,
    on_stderr = function(_, data)
      local msg = table.concat(data or {}, "\n"):match("^%s*(.-)%s*$")
      if msg ~= "" then
        vim.schedule(function()
          vim.notify("consolevim CDP: " .. msg, vim.log.levels.DEBUG)
        end)
      end
    end,
    on_exit = function(id)
      active_jobs[id] = nil
    end,
  })
  if jid > 0 then
    active_jobs[jid] = { job_id = jid, label = "cdp-bridge", kind = "cdp" }
    vim.notify(string.format("consolevim CDP bridge attached on port %d", cdp_port), vim.log.levels.INFO)
  end
end

---Connect (or launch) a Chromium/Brave browser with CDP debugging and bridge logs to Neovim.
---@param url? string
function M.start_browser(url)
  local ws = active_workspace()
  local ok, err = server.start({ workspace = ws })
  if not ok then
    vim.notify("consolevim server failed: " .. tostring(err), vim.log.levels.ERROR)
    return
  end

  local cdp = config.get().cdp
  if is_cdp_reachable(cdp.host, cdp.port) then
    spawn_cdp_bridge(cdp.host, cdp.port, ws)
    return
  end

  local browser = detect_browser()
  if not browser then
    vim.notify(
      string.format(
        "No CDP endpoint at %s:%d and no Chromium/Brave binary found. Start your browser with --remote-debugging-port=%d.",
        cdp.host,
        cdp.port,
        cdp.port
      ),
      vim.log.levels.WARN
    )
    return
  end

  local target_url = (url and url ~= "") and url or "http://localhost:5173"
  local profile_dir = string.format("%s/consolevim-browser-%d", vim.fn.stdpath("cache"), cdp.port)
  vim.fn.mkdir(profile_dir, "p")

  local bjid = vim.fn.jobstart({
    browser,
    "--remote-debugging-port=" .. tostring(cdp.port),
    "--user-data-dir=" .. profile_dir,
    "--no-first-run",
    target_url,
  }, {
    detach = true,
    on_exit = function(id)
      active_jobs[id] = nil
    end,
  })
  if bjid > 0 then
    active_jobs[bjid] = { job_id = bjid, label = browser, kind = "browser" }
  end

  vim.defer_fn(function()
    spawn_cdp_bridge(cdp.host, cdp.port, ws)
  end, 800)
end

---Stop all managed runner/bridge jobs.
function M.stop_all()
  for jid, _ in pairs(active_jobs) do
    pcall(vim.fn.jobstop, jid)
    active_jobs[jid] = nil
  end
end

function M.active_jobs()
  return active_jobs
end

return M
