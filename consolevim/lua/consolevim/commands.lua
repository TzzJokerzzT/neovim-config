-- User commands for consolevim.

local M = {}

local function cmd(name, fn, opts)
  vim.api.nvim_create_user_command(name, fn, opts or {})
end

function M.register()
  local server = require("consolevim.server")
  local store = require("consolevim.store")
  local runner = require("consolevim.runner")

  cmd("ConsoleVimStart", function()
    local ok, err = server.start()
    if ok then
      local addr = server.address()
      vim.notify(string.format("consolevim listening on %s:%d", addr.host, addr.port), vim.log.levels.INFO)
    else
      vim.notify("consolevim failed to start: " .. tostring(err), vim.log.levels.ERROR)
    end
  end, { desc = "Start consolevim TCP server" })

  cmd("ConsoleVimStop", function()
    runner.stop_all()
    server.stop()
    vim.notify("consolevim stopped", vim.log.levels.INFO)
  end, { desc = "Stop consolevim server and active runners" })

  cmd("ConsoleVimRun", function(args)
    runner.run_picker(args.args)
  end, { nargs = "?", desc = "Run script/file with consolevim preload" })

  cmd("ConsoleVimBrowser", function(args)
    runner.start_browser(args.args)
  end, { nargs = "?", desc = "Attach/launch browser CDP bridge" })

  cmd("ConsoleVimInspect", function()
    require("consolevim.ui.inspector").open()
  end, { desc = "Inspect consolevim logs on cursor line" })

  cmd("ConsoleVimViewer", function()
    require("consolevim.ui.viewer").toggle()
  end, { desc = "Toggle chronological log viewer" })

  cmd("ConsoleVimClear", function()
    store.clear_all()
  end, { desc = "Clear all consolevim logs" })

  cmd("ConsoleVimClearFile", function()
    local name = vim.api.nvim_buf_get_name(0)
    if name ~= "" then
      store.clear_file(name)
    end
  end, { desc = "Clear consolevim logs in current file" })

  cmd("ConsoleVimToggle", function()
    local visible = store.toggle_visible()
    vim.notify("consolevim inline logs " .. (visible and "enabled" or "hidden"), vim.log.levels.INFO)
  end, { desc = "Toggle inline virtual text visibility" })

  cmd("ConsoleVimStatus", function()
    local addr = server.address()
    local st = store.get()
    local sessions = vim.tbl_count(st.sessions)
    local total = #st.stream
    if addr then
      vim.notify(
        string.format(
          "consolevim: running on %s:%d | clients=%d | sessions=%d | logs=%d",
          addr.host,
          addr.port,
          server.client_count(),
          sessions,
          total
        ),
        vim.log.levels.INFO
      )
    else
      vim.notify(string.format("consolevim: stopped | buffered logs=%d", total), vim.log.levels.INFO)
    end
  end, { desc = "Show consolevim server and capture status" })
end

return M
