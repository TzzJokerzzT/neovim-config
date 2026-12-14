-- Inline EOL virtual text renderer with level icons, count badges,
-- execution delta timing, source badges, and stale dimming.

local config = require("consolevim.config")
local sourcemap = require("consolevim.sourcemap")
local store = require("consolevim.store")

local M = {}

local ns = vim.api.nvim_create_namespace("consolevim_virtual_text")

local LEVEL_HLS = {
  log = "ConsoleVimLog",
  info = "ConsoleVimInfo",
  warn = "ConsoleVimWarn",
  error = "ConsoleVimError",
  debug = "ConsoleVimDebug",
  dir = "ConsoleVimDebug",
  table = "ConsoleVimInfo",
  trace = "ConsoleVimDebug",
}

---Build extmark virt_text chunks for a single line bucket.
---@param lbucket table
---@return table[] chunks
function M.build_chunks(lbucket)
  local cfg = config.get()
  local ic = cfg.icons
  local entries = lbucket.entries or {}
  local latest = entries[#entries]
  if not latest then
    return {}
  end

  local stale = lbucket.stale or latest.stale
  local main_hl = stale and "ConsoleVimStale" or (LEVEL_HLS[latest.level] or "ConsoleVimLog")
  local icon = ic[latest.level] or ic.log

  local preview = (tostring(latest.preview or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
  local max_len = cfg.max_preview_len or 80
  if #preview > max_len then
    preview = preview:sub(1, max_len - 3) .. "..."
  end

  local chunks = {
    { "  " .. icon .. " " .. preview, main_hl },
  }

  if cfg.show_count and (lbucket.count or 1) > 1 then
    table.insert(chunks, { string.format(" ×%d", lbucket.count), stale and "ConsoleVimStale" or "ConsoleVimCount" })
  end

  if cfg.show_timing and latest.delta_ms and latest.delta_ms > 0 then
    table.insert(chunks, { string.format(" +%dms", latest.delta_ms), stale and "ConsoleVimStale" or "ConsoleVimTime" })
  end

  if cfg.show_source and latest.source then
    local src_label = latest.source == "browser" and "web" or latest.source
    local src_hl = stale and "ConsoleVimStale"
      or (latest.source == "browser" and "ConsoleVimSourceBrowser" or "ConsoleVimSourceNode")
    table.insert(chunks, { string.format(" [%s]", src_label), src_hl })
  end

  return chunks
end

---Render inline virtual text for a single buffer.
---@param bufnr number
function M.render_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  local st = store.get()
  if not st.visible then
    return
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return
  end

  local fbucket = store.get_file(name)
  if not fbucket then
    return
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for line_num, lbucket in pairs(fbucket) do
    local row = line_num - 1
    if row >= 0 and row < line_count then
      local chunks = M.build_chunks(lbucket)
      if #chunks > 0 then
        pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
          virt_text = chunks,
          virt_text_pos = "eol",
          priority = 15,
        })
      end
    end
  end
end

---Render virtual text on all loaded buffers (or only buffers matching `target_file`).
---@param target_file? string
function M.render_all(target_file)
  local ws = store.get().workspace_root
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == "" then
      local buf_name = vim.api.nvim_buf_get_name(bufnr)
      local norm = buf_name ~= "" and (sourcemap.normalize_path(buf_name, ws) or buf_name) or ""
      if not target_file or norm == target_file or buf_name == target_file then
        M.render_buffer(bufnr)
      end
    end
  end
end

function M.namespace()
  return ns
end

return M
