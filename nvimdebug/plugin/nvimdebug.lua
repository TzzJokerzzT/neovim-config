-- Lazy command stubs for nvimdebug so startup stays zero-cost until invoked.

if vim.g.loaded_nvimdebug then
  return
end
vim.g.loaded_nvimdebug = true

local function ensure_setup()
  require("nvimdebug").setup()
end

local lazy_cmds = {
  NvimDebugStart = { nargs = 0 },
  NvimDebugContinue = { nargs = 0 },
  NvimDebugRestart = { nargs = 0 },
  NvimDebugStop = { nargs = 0 },
  NvimDebugStopAll = { nargs = 0 },
  NvimDebugStepOver = { nargs = 0 },
  NvimDebugStepInto = { nargs = 0 },
  NvimDebugStepOut = { nargs = 0 },
  NvimDebugToggleUI = { nargs = 0 },
  NvimDebugSidebar = { nargs = 0 },
  NvimDebugConsole = { nargs = 0 },
  NvimDebugLaunch = { nargs = 0 },
  NvimDebugInitLaunch = { nargs = 0 },
  NvimDebugBreakpoint = { nargs = 0 },
  NvimDebugBreakpointCondition = { nargs = 0 },
  NvimDebugLogpoint = { nargs = 0 },
  NvimDebugBreakpointToggleEnable = { nargs = 0 },
  NvimDebugClearBreakpoints = { nargs = 0 },
  NvimDebugWatch = { nargs = "?", range = true },
  NvimDebugHover = { nargs = 0, range = true },
  NvimDebugSession = { nargs = 0 },
  NvimDebugExceptions = { nargs = 0 },
}

for name, opts in pairs(lazy_cmds) do
  vim.api.nvim_create_user_command(name, function(args)
    ensure_setup()
    local range_prefix = args.range > 0 and string.format("%d,%d", args.line1, args.line2) or ""
    local suffix = (args.args and args.args ~= "") and (" " .. args.args) or ""
    vim.cmd(range_prefix .. name .. suffix)
  end, opts)
end
