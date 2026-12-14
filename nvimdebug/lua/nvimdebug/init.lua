-- nvimdebug: VS Code-like debugger experience built on top of nvim-dap.

local commands = require("nvimdebug.commands")
local config = require("nvimdebug.config")
local dap_bridge = require("nvimdebug.dap_bridge")
local ui = require("nvimdebug.ui")

local M = {}

local initialized = false

---Setup nvimdebug with optional user configuration.
---@param opts? table
function M.setup(opts)
  config.setup(opts)
  commands.register()
  ui.setup()
  if not initialized then
    initialized = true
    dap_bridge.init()
  end
end

return M
