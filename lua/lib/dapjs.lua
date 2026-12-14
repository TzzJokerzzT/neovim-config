-- JavaScript/TypeScript debugging for nvim-dap, using js-debug-adapter.
--
-- LazyVim's `lang.typescript` extra registers a `pwa-node` adapter whose
-- command is the bare `js-debug-adapter`, resolved from $PATH. On hosts where
-- node is managed by mise that wrapper is not on $PATH, so the adapter here
-- points at the absolute mason wrapper instead. The wrapper itself resolves
-- `node` from PATH at run time.
--
-- Two launch variants share the same definition and differ only in `console`:
--   * internalConsole     — console.log lands in the dap REPL (<leader>dr)
--   * integratedTerminal  — console.log lands in a real terminal buffer
--
-- Wired by lua/plugins/dap.lua; specs in tests/dapjs_spec.lua.

local M = {}

---Absolute path to the mason-installed js-debug-adapter wrapper.
---@return string
local function adapter_bin()
  return vim.fn.stdpath("data") .. "/mason/bin/js-debug-adapter"
end

---nvim-dap `pwa-node` (js-debug) server adapter definition.
---@type table
M.adapter = {
  type = "server",
  host = "localhost",
  port = "${port}",
  executable = {
    command = adapter_bin(),
    args = { "${port}" },
  },
}

---Filetypes that share the JS/TS configurations below.
---@type string[]
M.filetypes = { "javascript", "typescript", "javascriptreact", "typescriptreact" }

---Shared launch/attach configurations for every JS/TS filetype.
---@type table[]
M.configurations = {
  {
    type = "pwa-node",
    request = "launch",
    name = "Launch this file (console -> dap REPL)",
    program = "${file}",
    cwd = "${workspaceFolder}",
    sourceMaps = true,
    console = "internalConsole",
    skipFiles = { "<node_internals>/**", "node_modules/**" },
  },
  {
    type = "pwa-node",
    request = "launch",
    name = "Launch this file (console -> terminal)",
    program = "${file}",
    cwd = "${workspaceFolder}",
    sourceMaps = true,
    console = "integratedTerminal",
    skipFiles = { "<node_internals>/**", "node_modules/**" },
  },
  {
    type = "pwa-node",
    request = "attach",
    name = "Attach to node process (port 9229)",
    port = 9229,
    cwd = "${workspaceFolder}",
    sourceMaps = true,
    skipFiles = { "<node_internals>/**", "node_modules/**" },
  },
}

---Register the `pwa-node` adapter and extend the configurations with nvim-dap.
---Idempotent: the adapter is replaced (the module owns its absolute path), while
---existing configurations are kept and only the module ones whose `name` is not
---already present are appended, so LazyVim's `lang.typescript` defaults survive:
---its "Launch file" (with `runtimeExecutable` tsx/ts-node), its process-picker
---"Attach", `skipFiles` and `resolveSourceMapLocations`. Each filetype gets its
---own deep copy, and TypeScript filetypes get `runtimeExecutable` on the launch
---variants so a `.ts` file still starts.
---Returns silently when `dap` is not available (for example before nvim-dap is
---installed, or when the module is required in a clean test run).
---@return boolean
function M.setup()
  local ok, dap = pcall(require, "dap")
  if not ok or not dap then
    return false
  end

  dap.adapters["pwa-node"] = M.adapter

  local ts_runtime = vim.fn.executable("tsx") == 1 and "tsx"
    or (vim.fn.executable("ts-node") == 1 and "ts-node" or nil)

  for _, ft in ipairs(M.filetypes) do
    local merged, seen = {}, {}
    for _, c in ipairs(dap.configurations[ft] or {}) do
      merged[#merged + 1] = c
      seen[c.name] = true
    end
    for _, c in ipairs(M.configurations) do
      if not seen[c.name] then
        local copy = vim.deepcopy(c)
        if ft:find("typescript") and copy.request == "launch" and ts_runtime then
          copy.runtimeExecutable = ts_runtime
        end
        merged[#merged + 1] = copy
      end
    end
    dap.configurations[ft] = merged
  end

  return true
end

return M
