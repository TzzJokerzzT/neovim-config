-- Theme-adaptive highlight groups for consolevim.

local M = {}

local links = {
  ConsoleVimLog = "DiagnosticOk",
  ConsoleVimInfo = "DiagnosticInfo",
  ConsoleVimWarn = "DiagnosticWarn",
  ConsoleVimError = "DiagnosticError",
  ConsoleVimDebug = "Special",
  ConsoleVimCount = "Number",
  ConsoleVimTime = "Comment",
  ConsoleVimSourceNode = "Function",
  ConsoleVimSourceBrowser = "Type",
  ConsoleVimStale = "Comment",
  ConsoleVimKey = "Identifier",
  ConsoleVimString = "String",
  ConsoleVimNumber = "Number",
  ConsoleVimBoolean = "Boolean",
  ConsoleVimHeader = "Title",
  ConsoleVimBorder = "FloatBorder",
}

function M.apply()
  for group, target in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end
end

return M
