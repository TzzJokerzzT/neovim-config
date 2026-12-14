-- Inline virtual text showing variable values at EOL near the stopped frame.

local config = require("nvimdebug.config")
local state = require("nvimdebug.state")

local M = {}

local ns = vim.api.nvim_create_namespace("nvimdebug_inline")

---Collect visible scope variables keyed by name from the active paused session.
---@param session table
---@return table<string, { value: string, changed: boolean }>
function M.collect_scope_vars(session)
  local map = {}
  if not session or session.status ~= "paused" then
    return map
  end
  for _, sc in ipairs(session.scopes or {}) do
    local ref = sc.variablesReference or 0
    local vars = session.vars_by_ref[ref] or {}
    local prev = session.prev_vars_by_ref[ref] or {}
    for _, v in ipairs(vars) do
      if v.name and not map[v.name] then
        local val = tostring(v.value or "")
        map[v.name] = {
          value = val,
          changed = prev[v.name] ~= nil and prev[v.name] ~= val,
        }
      end
    end
  end
  return map
end

---Compute virtual text items per 0-based line for a list of source lines.
---@param lines string[]
---@param vars_map table<string, { value: string, changed: boolean }>
---@param stop_line? number 1-based
---@return table<number, table[]>
function M.compute_line_annotations(lines, vars_map, stop_line)
  local out = {}
  if vim.tbl_isempty(vars_map) then
    return out
  end

  local min_row = stop_line and math.max(0, stop_line - 25) or 0
  local max_row = stop_line and math.min(#lines - 1, stop_line + 15) or (#lines - 1)

  for row = min_row, max_row do
    local text = lines[row + 1] or ""
    local seen = {}
    local chunks = {}
    for ident in text:gmatch("[%a_][%w_]*") do
      local info = vars_map[ident]
      if info and not seen[ident] then
        seen[ident] = true
        local val = (tostring(info.value or ""):gsub("\r\n", " "):gsub("[\r\n]", " "))
        if #val > 40 then
          val = val:sub(1, 37) .. "..."
        end
        if #chunks > 0 then
          table.insert(chunks, { ", ", "NvimDebugInlineValue" })
        else
          table.insert(chunks, { "  // ", "NvimDebugInlineValue" })
        end
        local hl = (info.changed and config.get().inline_values.highlight_changed) and "NvimDebugInlineChanged"
          or "NvimDebugInlineValue"
        table.insert(chunks, { string.format("%s = %s", ident, val), hl })
      end
    end
    if #chunks > 0 then
      out[row] = chunks
    end
  end

  return out
end

---Render inline values onto the stopped buffer (or clear when running/idle).
function M.render()
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) then
      vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    end
  end

  if not config.get().inline_values.enabled then
    return
  end

  local st = state.get()
  local active = state.active_session()
  local loc = st.stopped_location
  if not active or active.status ~= "paused" or not loc or not loc.file then
    return
  end

  local bufnr = vim.fn.bufnr(loc.file)
  if bufnr == -1 or not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end

  local vars_map = M.collect_scope_vars(active)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local annotations = M.compute_line_annotations(lines, vars_map, loc.line)

  for row, chunks in pairs(annotations) do
    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, row, 0, {
      virt_text = chunks,
      virt_text_pos = "eol",
      priority = 10,
    })
  end
end

return M
