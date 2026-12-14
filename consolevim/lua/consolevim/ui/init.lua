-- UI coordinator for consolevim: subscribes to store updates, manages
-- buffer autocmds (re-render on BufEnter, stale dimming on edit/save),
-- and refreshes theme highlights on ColorScheme.

local config = require("consolevim.config")
local highlights = require("consolevim.ui.highlights")
local store = require("consolevim.store")
local viewer = require("consolevim.ui.viewer")
local virtual_text = require("consolevim.ui.virtual_text")

local M = {}

local wired = false

function M.setup()
  highlights.apply()
  if wired then
    return
  end
  wired = true

  store.subscribe(function(topic, _, target_file)
    if topic == "log" or topic == "stale" or topic == "clear" then
      virtual_text.render_all(target_file)
      if viewer.is_open() then
        viewer.render()
      end
    elseif topic == "visibility" or topic == "reset" then
      virtual_text.render_all()
      if viewer.is_open() then
        viewer.render()
      end
    end
  end)

  local group = vim.api.nvim_create_augroup("ConsoleVimUI", { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      highlights.apply()
    end,
  })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufEnter" }, {
    group = group,
    callback = function(ev)
      store.rematch_buffer(ev.buf)
      virtual_text.render_buffer(ev.buf)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWritePost", "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function(ev)
      if not config.get().dim_on_edit then
        return
      end
      local name = vim.api.nvim_buf_get_name(ev.buf)
      if name ~= "" and store.get_file(name) then
        store.mark_file_stale(name)
      end
    end,
  })
end

return M
