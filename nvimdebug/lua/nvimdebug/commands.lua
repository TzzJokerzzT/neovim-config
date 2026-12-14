-- User commands for nvimdebug.

local M = {}

local function cmd(name, fn, opts)
  vim.api.nvim_create_user_command(name, fn, opts or {})
end

function M.register()
  cmd("NvimDebugStart", function()
    require("nvimdebug.launch").pick_and_run()
  end, { desc = "Pick and start a debug configuration" })

  cmd("NvimDebugContinue", function()
    require("nvimdebug.dap_bridge").continue_or_start()
  end, { desc = "Continue or start debugging" })

  cmd("NvimDebugRestart", function()
    require("nvimdebug.dap_bridge").restart()
  end, { desc = "Restart active debug session" })

  cmd("NvimDebugStop", function()
    require("nvimdebug.dap_bridge").terminate(false)
  end, { desc = "Stop active debug session" })

  cmd("NvimDebugStopAll", function()
    require("nvimdebug.dap_bridge").terminate(true)
  end, { desc = "Stop all debug sessions" })

  cmd("NvimDebugStepOver", function()
    require("nvimdebug.dap_bridge").step_over()
  end, { desc = "Debug step over" })

  cmd("NvimDebugStepInto", function()
    require("nvimdebug.dap_bridge").step_into()
  end, { desc = "Debug step into" })

  cmd("NvimDebugStepOut", function()
    require("nvimdebug.dap_bridge").step_out()
  end, { desc = "Debug step out" })

  cmd("NvimDebugToggleUI", function()
    require("nvimdebug.ui").toggle_all()
  end, { desc = "Toggle nvimdebug UI panels" })

  cmd("NvimDebugSidebar", function()
    require("nvimdebug.ui.sidebar").toggle()
  end, { desc = "Toggle nvimdebug sidebar" })

  cmd("NvimDebugConsole", function()
    require("nvimdebug.ui.drawer").toggle("console")
  end, { desc = "Toggle nvimdebug console drawer" })

  cmd("NvimDebugLaunch", function()
    require("nvimdebug.launch").pick_and_run()
  end, { desc = "Select launch configuration" })

  cmd("NvimDebugInitLaunch", function()
    local launch = require("nvimdebug.launch")
    launch.scaffold_launch_json(launch.find_workspace_root())
  end, { desc = "Create .vscode/launch.json template" })

  cmd("NvimDebugBreakpoint", function()
    require("nvimdebug.dap_bridge").toggle_breakpoint()
  end, { desc = "Toggle breakpoint at cursor" })

  cmd("NvimDebugBreakpointCondition", function()
    require("nvimdebug.dap_bridge").set_conditional_breakpoint()
  end, { desc = "Set conditional breakpoint at cursor" })

  cmd("NvimDebugLogpoint", function()
    require("nvimdebug.dap_bridge").set_logpoint()
  end, { desc = "Set logpoint at cursor" })

  cmd("NvimDebugBreakpointToggleEnable", function()
    require("nvimdebug.dap_bridge").toggle_breakpoint_enabled()
  end, { desc = "Enable or disable breakpoint at cursor" })

  cmd("NvimDebugClearBreakpoints", function()
    require("nvimdebug.dap_bridge").clear_breakpoints()
  end, { desc = "Clear all breakpoints" })

  cmd("NvimDebugWatch", function(args)
    local expr = args.args
    if expr == "" and args.range > 0 then
      expr = require("nvimdebug.ui.hover").extract_expression(true)
    elseif expr == "" then
      expr = vim.fn.input("Watch expression: ")
    end
    if expr ~= "" then
      require("nvimdebug.state").add_watch(expr)
      require("nvimdebug.dap_bridge").refresh_watches()
    end
  end, { nargs = "?", range = true, desc = "Add watch expression" })

  cmd("NvimDebugHover", function(args)
    require("nvimdebug.ui.hover").inspect_under_cursor(args.range > 0)
  end, { range = true, desc = "Inspect expression under cursor" })

  cmd("NvimDebugSession", function()
    local st = require("nvimdebug.state").get()
    local items = {}
    for _, sid in ipairs(st.session_order) do
      local s = st.sessions[sid]
      table.insert(items, { id = sid, label = string.format("%s [%s]", s.name, s.status) })
    end
    if #items == 0 then
      vim.notify("nvimdebug: no active sessions", vim.log.levels.INFO)
      return
    end
    vim.ui.select(items, {
      prompt = "Select active debug session:",
      format_item = function(item)
        return item.label
      end,
    }, function(choice)
      if choice then
        require("nvimdebug.state").set_active_session(choice.id)
      end
    end)
  end, { desc = "Switch active debug session" })

  cmd("NvimDebugExceptions", function()
    local st = require("nvimdebug.state").get()
    vim.ui.select(st.exception_filters, {
      prompt = "Toggle exception breakpoint filter:",
      format_item = function(ef)
        return string.format("[%s] %s", ef.enabled and "x" or " ", ef.label or ef.filter)
      end,
    }, function(choice)
      if choice then
        require("nvimdebug.dap_bridge").toggle_exception_filter(choice.filter)
      end
    end)
  end, { desc = "Toggle exception breakpoint filters" })
end

return M
