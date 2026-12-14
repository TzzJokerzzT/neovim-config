-- Lazy command stubs for consolevim.

if vim.g.loaded_consolevim then
  return
end
vim.g.loaded_consolevim = true

local function ensure_setup()
  require("consolevim").setup()
end

local lazy_cmds = {
  ConsoleVimStart = { nargs = 0 },
  ConsoleVimStop = { nargs = 0 },
  ConsoleVimRun = { nargs = "?" },
  ConsoleVimBrowser = { nargs = "?" },
  ConsoleVimInspect = { nargs = 0 },
  ConsoleVimViewer = { nargs = 0 },
  ConsoleVimClear = { nargs = 0 },
  ConsoleVimClearFile = { nargs = 0 },
  ConsoleVimToggle = { nargs = 0 },
  ConsoleVimStatus = { nargs = 0 },
}

for name, opts in pairs(lazy_cmds) do
  vim.api.nvim_create_user_command(name, function(args)
    ensure_setup()
    local suffix = (args.args and args.args ~= "") and (" " .. args.args) or ""
    vim.cmd(name .. suffix)
  end, opts)
end
