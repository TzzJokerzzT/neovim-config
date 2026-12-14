-- Specs for the JavaScript/TypeScript nvim-dap wiring (lua/lib/dapjs.lua).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/dapjs_spec.lua
--
-- The module is pure data plus an idempotent setup(), so this spec runs without
-- lazy or any plugin loaded. setup() is exercised against a stub `dap` module.

-- Resolve the module from this checkout, before anything else on the runtimepath.
vim.opt.rtp:prepend(vim.fn.getcwd())

local failures, total = {}, 0

local function trim(s)
  return (tostring(s):gsub("^%s*\n", ""):gsub("%s*$", ""))
end

local function eq(actual, expected, name)
  total = total + 1
  local same
  if type(actual) == "table" and type(expected) == "table" then
    same = vim.deep_equal(actual, expected)
  else
    same = trim(actual) == trim(expected)
  end
  if same then
    return true
  end
  failures[#failures + 1] = string.format(
    "%s\n  --- expected ---\n%s\n  --- actual ---\n%s",
    name,
    type(expected) == "table" and vim.inspect(expected) or trim(expected),
    type(actual) == "table" and vim.inspect(actual) or trim(actual)
  )
  return false
end

local function ok(cond, name, detail)
  total = total + 1
  if cond then
    return true
  end
  failures[#failures + 1] = detail and (name .. "\n  --- detail ---\n" .. trim(detail)) or name
  return false
end

local dapjs = require("lib.dapjs")
local mason_adapter = vim.fn.stdpath("data") .. "/mason/bin/js-debug-adapter"

-- ── R1: the pwa-node adapter definition ───────────────────────────────────
do
  eq(dapjs.adapter.type, "server", "R1 adapter is a server adapter")
  eq(dapjs.adapter.host, "localhost", "R1 adapter listens on localhost")
  eq(dapjs.adapter.port, "${port}", "R1 adapter port is the ${port} placeholder")
  ok(type(dapjs.adapter.executable) == "table", "R1 adapter has an executable table", vim.inspect(dapjs.adapter))
  eq(
    dapjs.adapter.executable and dapjs.adapter.executable.command,
    mason_adapter,
    "R1 adapter executable uses the mason js-debug-adapter wrapper"
  )
  ok(
    vim.tbl_contains((dapjs.adapter.executable and dapjs.adapter.executable.args) or {}, "${port}"),
    "R1 adapter args pass ${port}",
    vim.inspect(dapjs.adapter.executable and dapjs.adapter.executable.args)
  )
  ok(
    vim.fn.executable(dapjs.adapter.executable and dapjs.adapter.executable.command or "") == 1,
    "R1 adapter executable exists and is executable on this machine",
    tostring(dapjs.adapter.executable and dapjs.adapter.executable.command)
  )
end

-- ── R2: the four JS/TS filetypes ──────────────────────────────────────────
do
  local expected = { "javascript", "typescript", "javascriptreact", "typescriptreact" }
  eq(#dapjs.filetypes, #expected, "R2 four filetypes are registered")
  for _, ft in ipairs(expected) do
    ok(vim.tbl_contains(dapjs.filetypes, ft), ("R2 filetype %s is registered"):format(ft), vim.inspect(dapjs.filetypes))
  end
end

-- ── R3: configuration shape ───────────────────────────────────────────────
do
  local adapters = { ["pwa-node"] = dapjs.adapter }
  ok(#dapjs.configurations > 0, "R3 configurations are not empty")

  local console_by_name = {}
  for _, config in ipairs(dapjs.configurations) do
    local label = tostring(config.name)
    ok(type(config.name) == "string" and config.name ~= "", "R3 configuration has a non-empty name", label)
    ok(config.type ~= nil and adapters[config.type] ~= nil, ("R3 %s type exists in the adapters table"):format(label), tostring(config.type))
    ok(
      config.request == "launch" or config.request == "attach",
      ("R3 %s request is launch or attach"):format(label),
      tostring(config.request)
    )
    if config.request == "launch" then
      eq(config.program, "${file}", ("R3 %s launches the current file"):format(label))
      ok(
        type(config.cwd) == "string" and config.cwd ~= "",
        ("R3 %s launch has a cwd"):format(label),
        tostring(config.cwd)
      )
      if config.console then
        console_by_name[config.console] = config.name
      end
    elseif config.request == "attach" then
      ok(
        config.port == 9229 or tostring(config.port) == "9229",
        ("R3 %s attach carries the node --inspect port 9229"):format(label),
        tostring(config.port)
      )
      ok(
        type(config.cwd) == "string" and config.cwd ~= "",
        ("R3 %s attach has a cwd"):format(label),
        tostring(config.cwd)
      )
    end
  end

  ok(
    console_by_name["internalConsole"] ~= nil,
    "R3 one launch configuration sends console.log to the dap REPL (internalConsole)",
    vim.inspect(console_by_name)
  )
  ok(
    console_by_name["integratedTerminal"] ~= nil,
    "R3 one launch configuration sends console.log to a real terminal (integratedTerminal)",
    vim.inspect(console_by_name)
  )
  ok(
    console_by_name["internalConsole"] ~= console_by_name["integratedTerminal"],
    "R3 the two console configurations have distinct names"
  )
end

-- ── R4: setup() registers the adapter and one shared config list ──────────
do
  local previous = package.loaded["dap"]
  local fake = { adapters = {}, configurations = {} }
  package.loaded["dap"] = fake

  local first_ok, first_err = pcall(dapjs.setup)
  ok(first_ok, "R4 setup() runs with dap available", tostring(first_err))
  local second_ok, second_err = pcall(dapjs.setup)
  ok(second_ok, "R4 setup() is idempotent", tostring(second_err))

  eq(fake.adapters["pwa-node"], dapjs.adapter, "R4 setup registers the pwa-node adapter")

  for _, ft in ipairs(dapjs.filetypes) do
    local configs = fake.configurations[ft]
    ok(
      type(configs) == "table" and #configs > 0,
      ("R4 setup assigns configurations to %s"):format(ft),
      vim.inspect(configs)
    )
  end

  eq(
    fake.configurations.javascript,
    dapjs.configurations,
    "R4 javascript gets the module list untouched (no pre-existing configs)"
  )
  ok(
    not rawequal(fake.configurations.javascript, dapjs.configurations),
    "R4 setup deep-copies the configurations list"
  )

  fake.configurations.javascript[1].name = "mutated"
  ok(dapjs.configurations[1].name ~= "mutated", "R4 mutating an assigned list cannot leak into the module data")
  ok(fake.configurations.typescript[1].name ~= "mutated", "R4 each filetype gets its own copy")

  package.loaded["dap"] = nil
  local missing_ok, missing_err = pcall(dapjs.setup)
  ok(missing_ok, "R4 setup() does not throw when dap is unavailable", tostring(missing_err))

  package.loaded["dap"] = previous
end

-- ── R5: setup() extends what LazyVim already registered ──────────────────
-- LazyVim's lang.typescript extra registers its own pwa-node adapter and a
-- configuration list per filetype ("Launch file" with runtimeExecutable
-- tsx/ts-node, "Attach" with a process picker, skipFiles, sourceMaps,
-- resolveSourceMapLocations). Replacing that list silently drops TypeScript
-- launching and the process-picker attach, so setup() must extend it.
do
  local previous = package.loaded["dap"]
  local lazyvim = {
    {
      type = "pwa-node",
      request = "launch",
      name = "Launch file",
      program = "${file}",
      cwd = "${workspaceFolder}",
      sourceMaps = true,
      runtimeExecutable = "tsx",
      skipFiles = { "<node_internals>/**" },
      resolveSourceMapLocations = { "${workspaceFolder}/**" },
    },
    {
      type = "pwa-node",
      request = "attach",
      name = "Attach",
      processId = function()
        return 1
      end,
      cwd = "${workspaceFolder}",
    },
  }
  local fake = {
    adapters = {},
    configurations = {
      javascript = vim.deepcopy(lazyvim),
      typescript = vim.deepcopy(lazyvim),
      javascriptreact = vim.deepcopy(lazyvim),
      typescriptreact = vim.deepcopy(lazyvim),
    },
  }
  package.loaded["dap"] = fake

  local ok_run, run_err = pcall(dapjs.setup)
  ok(ok_run, "R5 setup() runs over an existing LazyVim configuration list", tostring(run_err))

  local js = fake.configurations.javascript
  eq(js[1].name, "Launch file", "R5 LazyVim's launch configuration keeps its place at the front")
  eq(js[2].name, "Attach", "R5 LazyVim's attach configuration survives")
  ok(js[2].processId ~= nil, "R5 the process-picker attach keeps its processId")
  eq(
    #js,
    #lazyvim + #dapjs.configurations,
    "R5 the module configurations are appended after the existing ones"
  )

  dapjs.setup()
  eq(
    #fake.configurations.javascript,
    #lazyvim + #dapjs.configurations,
    "R5 a second setup() does not duplicate the appended configurations"
  )

  local ts_variant
  for _, c in ipairs(fake.configurations.typescript) do
    if c.console == "internalConsole" then
      ts_variant = c
    end
  end
  -- tsx if available, else ts-node if available, else nil so node's own type
  -- stripping handles the .ts file instead of pointing at a missing binary.
  local expected_runtime = vim.fn.executable("tsx") == 1 and "tsx"
    or (vim.fn.executable("ts-node") == 1 and "ts-node" or nil)
  eq(
    ts_variant and ts_variant.runtimeExecutable,
    expected_runtime,
    "R5 the typescript launch variants use the TS runtime that exists, or none",
    vim.inspect(ts_variant)
  )

  local js_variant
  for _, c in ipairs(fake.configurations.javascript) do
    if c.console == "internalConsole" then
      js_variant = c
    end
  end
  eq(
    js_variant and js_variant.runtimeExecutable,
    nil,
    "R5 javascript launch variants do not claim a TypeScript runtime"
  )

  package.loaded["dap"] = previous
end

-- ── summary ───────────────────────────────────────────────────────────────
if #failures > 0 then
  print(("\n%d/%d checks failed\n"):format(#failures, total))
  for _, f in ipairs(failures) do
    print("✗ " .. f .. "\n")
  end
  os.exit(1)
end

print(("all %d checks passed"):format(total))
os.exit(0)
