-- Compact floating VS Code-style debug toolbar with clickable buttons.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_toolbar")
local buf = nil
local win = nil
local last_buttons = {}

---Build toolbar layout text, highlights, and clickable button hitboxes.
---@param st? table
---@return { text: string, highlights: table[], buttons: table[] }
function M.build_layout(st)
  st = st or state.get()
  local ic = config.get().icons
  local active = st.active_session_id and st.sessions[st.active_session_id] or nil
  local status = active and active.status or "idle"

  local is_running = status == "running"
  local play_label = is_running and (ic.pause .. " Pause") or (ic.play .. " Continue")

  local defs = {
    { action = "continue", label = play_label },
    { action = "step_over", label = ic.step_over .. " Over" },
    { action = "step_into", label = ic.step_into .. " Into" },
    { action = "step_out", label = ic.step_out .. " Out" },
    { action = "restart", label = ic.restart .. " Restart" },
    { action = "stop", label = ic.stop .. " Stop" },
  }

  local parts = {}
  local buttons = {}
  local hls = {}
  local col = 1 -- leading space

  parts[#parts + 1] = " "
  for i, d in ipairs(defs) do
    local s = col
    parts[#parts + 1] = d.label
    local e = s + #d.label
    buttons[#buttons + 1] = { start_col = s, end_col = e, action = d.action, label = d.label }
    hls[#hls + 1] = { col_start = s, col_end = e, group = "NvimDebugToolbarBtn" }
    col = e
    if i < #defs then
      parts[#parts + 1] = " │ "
      col = col + 3
    end
  end

  local pill_text = status == "paused" and " ● Paused " or (is_running and " ▶ Running " or " ■ Idle ")
  local pill_hl = status == "paused" and "NvimDebugStatusPaused"
    or (is_running and "NvimDebugStatusRunning" or "NvimDebugStatusStopped")

  parts[#parts + 1] = " │"
  col = col + 2
  local ps = col
  parts[#parts + 1] = pill_text
  local pe = ps + #pill_text
  hls[#hls + 1] = { col_start = ps, col_end = pe, group = pill_hl }

  local text = (table.concat(parts):gsub("\r\n", " "):gsub("[\r\n]", " "))
  return { text = text, highlights = hls, buttons = buttons }
end

---Resolve a 0-based column position against current toolbar buttons.
---@param col number
---@param buttons? table[]
---@return string|nil action
function M.hit_test(col, buttons)
  for _, b in ipairs(buttons or last_buttons) do
    if col >= b.start_col and col < b.end_col then
      return b.action
    end
  end
  return nil
end

local function dispatch(action)
  local bridge = require("nvimdebug.dap_bridge")
  if action == "continue" then
    bridge.continue_or_start()
  elseif action == "step_over" then
    bridge.step_over()
  elseif action == "step_into" then
    bridge.step_into()
  elseif action == "step_out" then
    bridge.step_out()
  elseif action == "restart" then
    bridge.restart()
  elseif action == "stop" then
    bridge.terminate(false)
  end
end

function M.render()
  if not buf or not vim.api.nvim_buf_is_valid(buf) or not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  local layout = M.build_layout(state.get())
  last_buttons = layout.buttons

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { layout.text })
  vim.bo[buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for _, hl in ipairs(layout.highlights) do
    pcall(vim.api.nvim_buf_add_highlight, buf, ns, hl.group, 0, hl.col_start, hl.col_end)
  end

  local width = vim.fn.strdisplaywidth(layout.text)
  local pos = config.get().toolbar.position
  local col = pos == "top-center" and math.max(0, math.floor((vim.o.columns - width) / 2))
    or math.max(0, vim.o.columns - width - 3)
  pcall(vim.api.nvim_win_set_config, win, {
    relative = "editor",
    row = 1,
    col = col,
    width = math.max(20, width),
    height = 1,
  })
end

function M.open()
  if not config.get().toolbar.enabled then
    return nil
  end
  if win and vim.api.nvim_win_is_valid(win) then
    M.render()
    return win
  end
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].filetype = "nvimdebug_toolbar"

    vim.keymap.set("n", "<LeftMouse>", function()
      local pos = vim.fn.getmousepos()
      if pos.winid == win and pos.wincol > 0 then
        local action = M.hit_test(pos.wincol - 1)
        if action then
          dispatch(action)
        end
      end
    end, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "q", M.close, { buffer = buf, silent = true, nowait = true })
  end

  local layout = M.build_layout(state.get())
  last_buttons = layout.buttons
  local width = vim.fn.strdisplaywidth(layout.text)
  local pos = config.get().toolbar.position
  local col = pos == "top-center" and math.max(0, math.floor((vim.o.columns - width) / 2))
    or math.max(0, vim.o.columns - width - 3)

  win = vim.api.nvim_open_win(buf, false, {
    relative = "editor",
    row = 1,
    col = col,
    width = math.max(20, width),
    height = 1,
    style = "minimal",
    border = "rounded",
    focusable = false,
    zindex = 45,
  })
  vim.wo[win].winhighlight = "Normal:NvimDebugToolbarBg,FloatBorder:NvimDebugToolbarBorder"
  M.render()
  return win
end

function M.close()
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
  win = nil
end

function M.is_open()
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

return M
