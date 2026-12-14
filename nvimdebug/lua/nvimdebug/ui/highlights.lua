-- Theme-adaptive highlight groups for nvimdebug.

local M = {}

local links = {
  NvimDebugSectionHeader = "Title",
  NvimDebugSectionIcon = "Special",
  NvimDebugScopeTitle = "Directory",
  NvimDebugVarName = "Identifier",
  NvimDebugVarType = "Type",
  NvimDebugVarValue = "String",
  NvimDebugVarChanged = "DiagnosticWarn",
  NvimDebugFrameActive = "DiagnosticInfo",
  NvimDebugFrameInactive = "Normal",
  NvimDebugFramePath = "Comment",
  NvimDebugBpEnabled = "DiagnosticError",
  NvimDebugBpDisabled = "Comment",
  NvimDebugBpCondition = "DiagnosticWarn",
  NvimDebugBpLogpoint = "DiagnosticHint",
  NvimDebugToolbarBg = "NormalFloat",
  NvimDebugToolbarBorder = "FloatBorder",
  NvimDebugToolbarBtn = "Function",
  NvimDebugStatusRunning = "DiagnosticOk",
  NvimDebugStatusPaused = "DiagnosticWarn",
  NvimDebugStatusStopped = "Comment",
  NvimDebugStoppedLine = "CursorLine",
  NvimDebugStoppedSign = "DiagnosticWarn",
  NvimDebugInlineValue = "Comment",
  NvimDebugInlineChanged = "DiagnosticWarn",
  NvimDebugConsolePrompt = "Keyword",
  NvimDebugConsoleError = "DiagnosticError",
  NvimDebugConsoleTabActive = "TabLineSel",
  NvimDebugConsoleTabInactive = "TabLine",
  NvimDebugWatchError = "DiagnosticError",
}

---Apply all highlight group links (idempotent; safe to call on ColorScheme).
function M.apply()
  for group, target in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = target, default = true })
  end
end

return M
