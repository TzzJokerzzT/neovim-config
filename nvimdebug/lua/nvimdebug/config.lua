-- Configuration store for nvimdebug.

local M = {}

---@class NvimDebugConfig
M.defaults = {
  sidebar = {
    position = "left", -- "left" | "right"
    width = 42,
    sections = { "variables", "watch", "callstack", "breakpoints" },
  },
  drawer = {
    height = 14,
    default_tab = "console", -- "console" | "output"
    max_entries = 500,
  },
  toolbar = {
    enabled = true,
    position = "top-right", -- "top-right" | "top-center"
  },
  inline_values = {
    enabled = true,
    highlight_changed = true,
  },
  auto_open = true,
  auto_close = false,
  persistence = {
    enabled = true,
    dir = vim.fn.stdpath("data") .. "/nvimdebug",
  },
  adapters = {
    js_ts = true,
    rust = true,
  },
  icons = {
    expanded = "▾",
    collapsed = "▸",
    bp_enabled = "●",
    bp_disabled = "○",
    bp_condition = "◆",
    bp_logpoint = "◈",
    stopped = "▶",
    play = "▶",
    pause = "⏸",
    step_over = "⏭",
    step_into = "⤵",
    step_out = "⤴",
    restart = "↻",
    stop = "■",
    checked = "[x]",
    unchecked = "[ ]",
  },
  keymaps = {
    fkeys = true,
  },
}

---@type NvimDebugConfig
M.current = vim.deepcopy(M.defaults)

---Merge user options into the active configuration.
---@param opts? table
---@return NvimDebugConfig
function M.setup(opts)
  M.current = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.current
end

---Return the active configuration.
---@return NvimDebugConfig
function M.get()
  return M.current
end

return M
