-- Configuration store for consolevim.

local M = {}

local function default_discovery_dir()
  local ok, run_dir = pcall(vim.fn.stdpath, "run")
  if ok and type(run_dir) == "string" and run_dir ~= "" then
    return run_dir .. "/consolevim"
  end
  local uid = (vim.uv or vim.loop).getuid and (vim.uv or vim.loop).getuid() or "user"
  return string.format("/tmp/consolevim-%s", tostring(uid))
end

---@class ConsoleVimConfig
M.defaults = {
  host = "127.0.0.1",
  port = 0, -- 0 = OS-assigned ephemeral port
  discovery_dir = default_discovery_dir(),
  max_history_per_line = 50,
  max_stream_entries = 1000,
  max_preview_len = 80,
  show_count = true,
  show_timing = true,
  show_source = true,
  dim_on_edit = true,
  dim_on_restart = true,
  clear_on_restart = false,
  cdp = {
    host = "127.0.0.1",
    port = 9222,
    browser = "auto", -- "auto" | "chromium" | "brave" | "google-chrome"
  },
  viewer = {
    height = 14,
  },
  inspector = {
    max_width = 96,
    max_height = 28,
  },
  icons = {
    log = "●",
    info = "ℹ",
    warn = "▲",
    error = "✖",
    debug = "◆",
    table = "▦",
    trace = "↳",
    expanded = "▾",
    collapsed = "▸",
  },
}

---@type ConsoleVimConfig
M.current = vim.deepcopy(M.defaults)

---Merge user configuration into defaults.
---@param opts? table
---@return ConsoleVimConfig
function M.setup(opts)
  M.current = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.current
end

---@return ConsoleVimConfig
function M.get()
  return M.current
end

return M
