-- UI coordinator subscribing to state updates and orchestrating all panels.

local drawer = require("nvimdebug.ui.drawer")
local highlights = require("nvimdebug.ui.highlights")
local inline = require("nvimdebug.ui.inline")
local sidebar = require("nvimdebug.ui.sidebar")
local signs = require("nvimdebug.ui.signs")
local state = require("nvimdebug.state")
local toolbar = require("nvimdebug.ui.toolbar")

local M = {}

local wired = false

function M.setup()
  highlights.apply()
  if wired then
    return
  end
  wired = true

  state.subscribe(function(topic)
    if topic == "variables" or topic == "watch" or topic == "callstack" or topic == "accordion" or topic == "session" then
      sidebar.render()
      toolbar.render()
      inline.render()
      signs.render_all()
    elseif topic == "breakpoints" then
      sidebar.render()
      signs.render_all()
    elseif topic == "console" or topic == "output" then
      drawer.render()
    elseif topic == "reset" then
      sidebar.render()
      drawer.render()
      toolbar.render()
      inline.render()
      signs.render_all()
    end
  end)

  local group = vim.api.nvim_create_augroup("NvimDebugUI", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      highlights.apply()
    end,
  })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter" }, {
    group = group,
    callback = function(ev)
      signs.render_buffer(ev.buf)
      inline.render()
    end,
  })
end

function M.open_on_debug()
  sidebar.open()
  drawer.open()
  toolbar.open()
  inline.render()
  signs.render_all()
end

function M.close_all()
  sidebar.close()
  drawer.close()
  toolbar.close()
end

function M.toggle_all()
  if sidebar.is_open() or drawer.is_open() or toolbar.is_open() then
    M.close_all()
  else
    M.open_on_debug()
  end
end

return M
