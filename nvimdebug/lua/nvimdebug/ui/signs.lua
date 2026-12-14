-- Gutter signs and stopped-line extmarks for nvimdebug.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_signs")

local function icons()
  return config.get().icons
end

---Render breakpoint signs and stopped-line marker onto a loaded buffer.
---@param bufnr number
function M.render_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return
  end

  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local ic = icons()
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  local bps = state.get().breakpoints[name] or {}

  for _, bp in ipairs(bps) do
    local row = bp.line - 1
    if row >= 0 and row < line_count then
      local sign_text = ic.bp_enabled
      local sign_hl = "NvimDebugBpEnabled"
      if not bp.enabled then
        sign_text = ic.bp_disabled
        sign_hl = "NvimDebugBpDisabled"
      elseif bp.log_message then
        sign_text = ic.bp_logpoint
        sign_hl = "NvimDebugBpLogpoint"
      elseif bp.condition then
        sign_text = ic.bp_condition
        sign_hl = "NvimDebugBpCondition"
      end

      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
        sign_text = sign_text,
        sign_hl_group = sign_hl,
        priority = 20,
      })
    end
  end

  local stopped = state.get().stopped_location
  if stopped and stopped.file == name and stopped.line then
    local row = stopped.line - 1
    if row >= 0 and row < line_count then
      pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
        sign_text = ic.stopped,
        sign_hl_group = "NvimDebugStoppedSign",
        line_hl_group = "NvimDebugStoppedLine",
        priority = 30,
      })
    end
  end
end

---Refresh signs across all loaded file buffers.
function M.render_all()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == "" then
      M.render_buffer(bufnr)
    end
  end
end

return M
