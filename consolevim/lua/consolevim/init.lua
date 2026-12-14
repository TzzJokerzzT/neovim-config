-- consolevim: Console Ninja-like live inline runtime logger for JS/TS.

local commands = require("consolevim.commands")
local config = require("consolevim.config")
local runner = require("consolevim.runner")
local server = require("consolevim.server")
local ui = require("consolevim.ui")

local M = {}

local wired = false

---Setup consolevim with optional user configuration.
---@param opts? table
function M.setup(opts)
  config.setup(opts)
  commands.register()
  ui.setup()

  if not wired then
    wired = true
    local group = vim.api.nvim_create_augroup("ConsoleVimLifecycle", { clear = true })
    vim.api.nvim_create_autocmd("VimLeavePre", {
      group = group,
      callback = function()
        runner.stop_all()
        server.stop()
      end,
    })
  end
end

return M
