-- First-class DAP adapter registration and zero-config project detection
-- for JS/TS (Node, Bun, Chrome/Vite/Next/Astro) and Rust (codelldb).

local config = require("nvimdebug.config")

local M = {}

local function mason_bin(name)
  return vim.fn.stdpath("data") .. "/mason/bin/" .. name
end

local function resolve_executable(name)
  local mason = mason_bin(name)
  if vim.fn.executable(mason) == 1 then
    return mason
  end
  if vim.fn.executable(name) == 1 then
    return name
  end
  return mason
end

local function read_json(path)
  local uv = vim.uv or vim.loop
  local st = uv.fs_stat(path)
  if not st then
    return nil
  end
  local lines = vim.fn.readfile(path)
  local ok, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  return ok and data or nil
end

local function file_exists(path)
  local uv = vim.uv or vim.loop
  return uv.fs_stat(path) ~= nil
end

local function first_existing(dir, candidates)
  for _, name in ipairs(candidates) do
    if file_exists(dir .. "/" .. name) then
      return name
    end
  end
  return nil
end

---Register first-class adapters (`pwa-node`, `pwa-chrome`, `codelldb`) with nvim-dap.
---@param dap_mod? table Optional dap module (for testing)
function M.register(dap_mod)
  local dap = dap_mod
  if not dap then
    local ok, mod = pcall(require, "dap")
    if not ok or not mod then
      return false
    end
    dap = mod
  end

  local cfg = config.get()

  if cfg.adapters.js_ts then
    local js_debug = resolve_executable("js-debug-adapter")
    local js_server = {
      type = "server",
      host = "localhost",
      port = "${port}",
      executable = {
        command = js_debug,
        args = { "${port}" },
      },
    }
    dap.adapters["pwa-node"] = js_server
    dap.adapters["pwa-chrome"] = js_server
    -- VS Code compatibility aliases
    dap.adapters["node"] = js_server
    dap.adapters["chrome"] = js_server
  end

  if cfg.adapters.rust then
    local codelldb = resolve_executable("codelldb")
    dap.adapters["codelldb"] = {
      type = "server",
      port = "${port}",
      executable = {
        command = codelldb,
        args = { "--port", "${port}" },
      },
    }
  end

  return true
end

---Detect the Node/JS package manager in workspace_root.
---@param workspace_root string
---@return string
function M.detect_pkg_manager(workspace_root)
  if file_exists(workspace_root .. "/bun.lock") or file_exists(workspace_root .. "/bun.lockb") then
    return "bun"
  end
  if file_exists(workspace_root .. "/pnpm-lock.yaml") then
    return "pnpm"
  end
  if file_exists(workspace_root .. "/yarn.lock") then
    return "yarn"
  end
  return "npm"
end

---Parse minimal package name / binary targets from Cargo.toml.
---@param cargo_path string
---@return { name: string|nil, bins: string[] }
local function parse_cargo_toml(cargo_path)
  local res = { name = nil, bins = {} }
  if not file_exists(cargo_path) then
    return res
  end
  local lines = vim.fn.readfile(cargo_path)
  local section = ""
  for _, line in ipairs(lines) do
    local sec = line:match("^%s*%[([%w%._%-]+)%]%s*$") or line:match("^%s*%[%[([%w%._%-]+)%]%]%s*$")
    if sec then
      section = sec
    else
      local key, val = line:match('^%s*([%w_]+)%s*=%s*"([^"]+)"')
      if key == "name" and val then
        if section == "package" and not res.name then
          res.name = val
        elseif section == "bin" then
          table.insert(res.bins, val)
        end
      end
    end
  end
  return res
end

---Generate zero-config debug configurations and compounds for a workspace.
---@param workspace_root string
---@param current_file? string
---@return { configurations: table[], compounds: table[] }
function M.detect_configs(workspace_root, current_file)
  local configs = {}
  local compounds = {}
  if not workspace_root or workspace_root == "" then
    return { configurations = configs, compounds = compounds }
  end

  local pkg = read_json(workspace_root .. "/package.json")
  local has_js_file = current_file
    and (
      current_file:match("%.js$")
      or current_file:match("%.mjs$")
      or current_file:match("%.cjs$")
      or current_file:match("%.ts$")
      or current_file:match("%.tsx$")
      or current_file:match("%.jsx$")
    )

  if pkg or has_js_file then
    local pm = M.detect_pkg_manager(workspace_root)
    local is_ts = current_file and (current_file:match("%.ts$") or current_file:match("%.tsx$"))
    local ts_runtime = nil
    if pm == "bun" and vim.fn.executable("bun") == 1 then
      ts_runtime = "bun"
    elseif vim.fn.executable("tsx") == 1 then
      ts_runtime = "tsx"
    elseif vim.fn.executable("ts-node") == 1 then
      ts_runtime = "ts-node"
    elseif vim.fn.executable("bun") == 1 then
      ts_runtime = "bun"
    end

    local file_cfg = {
      type = "pwa-node",
      request = "launch",
      name = "JS/TS: Launch current file",
      program = "${file}",
      cwd = "${workspaceFolder}",
      sourceMaps = true,
      console = "internalConsole",
      skipFiles = { "<node_internals>/**", "node_modules/**" },
      _source = "detected",
    }
    if is_ts and ts_runtime then
      file_cfg.runtimeExecutable = ts_runtime
    end
    table.insert(configs, file_cfg)

    if pm == "bun" or vim.fn.executable("bun") == 1 then
      table.insert(configs, {
        type = "pwa-node",
        request = "launch",
        name = "Bun: Launch current file",
        runtimeExecutable = "bun",
        program = "${file}",
        cwd = "${workspaceFolder}",
        sourceMaps = true,
        console = "internalConsole",
        _source = "detected",
      })
    end

    table.insert(configs, {
      type = "pwa-node",
      request = "attach",
      name = "Node/Bun: Attach (port 9229)",
      port = 9229,
      cwd = "${workspaceFolder}",
      sourceMaps = true,
      skipFiles = { "<node_internals>/**", "node_modules/**" },
      _source = "detected",
    })

    if pkg and type(pkg.scripts) == "table" then
      local web_port = nil
      local web_label = nil
      if first_existing(workspace_root, { "vite.config.ts", "vite.config.js", "vite.config.mjs" }) then
        web_port = 5173
        web_label = "Vite"
      elseif first_existing(workspace_root, { "next.config.ts", "next.config.mjs", "next.config.js" }) then
        web_port = 3000
        web_label = "Next.js"
      elseif first_existing(workspace_root, { "astro.config.mjs", "astro.config.ts", "astro.config.js" }) then
        web_port = 4321
        web_label = "Astro"
      end

      local dev_name = nil
      if pkg.scripts.dev then
        dev_name = string.format("%s: dev script", pm)
        table.insert(configs, {
          type = "pwa-node",
          request = "launch",
          name = dev_name,
          runtimeExecutable = pm,
          runtimeArgs = { "run", "dev" },
          cwd = "${workspaceFolder}",
          sourceMaps = true,
          console = "integratedTerminal",
          skipFiles = { "<node_internals>/**", "node_modules/**" },
          _source = "detected",
        })
      end

      if pkg.scripts.test then
        table.insert(configs, {
          type = "pwa-node",
          request = "launch",
          name = string.format("%s: test script", pm),
          runtimeExecutable = pm,
          runtimeArgs = { "run", "test" },
          cwd = "${workspaceFolder}",
          sourceMaps = true,
          console = "internalConsole",
          skipFiles = { "<node_internals>/**", "node_modules/**" },
          _source = "detected",
        })
      end

      if web_port then
        local browser_name = string.format("%s: Launch Browser (localhost:%d)", web_label, web_port)
        table.insert(configs, {
          type = "pwa-chrome",
          request = "launch",
          name = browser_name,
          url = string.format("http://localhost:%d", web_port),
          webRoot = "${workspaceFolder}",
          sourceMaps = true,
          _source = "detected",
        })
        if dev_name then
          table.insert(compounds, {
            name = string.format("%s Full-Stack (Dev + Browser)", web_label),
            configurations = { dev_name, browser_name },
            stopAll = true,
            _source = "detected",
          })
        end
      end
    end
  end

  local cargo_path = workspace_root .. "/Cargo.toml"
  if file_exists(cargo_path) then
    local cargo = parse_cargo_toml(cargo_path)
    local bin_name = cargo.bins[1] or cargo.name or "${workspaceFolderBasename}"
    table.insert(configs, {
      type = "codelldb",
      request = "launch",
      name = string.format("Rust: Launch %s (codelldb)", bin_name),
      program = string.format("${workspaceFolder}/target/debug/%s", bin_name),
      cwd = "${workspaceFolder}",
      stopOnEntry = false,
      preLaunchTask = "cargo build",
      _source = "detected",
    })
    table.insert(configs, {
      type = "codelldb",
      request = "launch",
      name = "Rust: Debug tests (codelldb)",
      program = function()
        return vim.fn.input("Path to test binary: ", workspace_root .. "/target/debug/deps/", "file")
      end,
      cwd = "${workspaceFolder}",
      stopOnEntry = false,
      _source = "detected",
    })
  end

  return { configurations = configs, compounds = compounds }
end

return M
