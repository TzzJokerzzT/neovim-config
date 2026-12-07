-- The built-in selector: a configurable window over the project list.
--
-- Layout, size, border, title, blend, icons, rows and keymaps all come from
-- `opts.design` (S25). It has no dependency on a picker plugin: it is the
-- fallback that always works, and can be selected explicitly with
-- `picker = "window"`.

local M = {}

local function config()
  return require("projects.config").get()
end

local function design()
  return config().design
end

local HL = {
  selected = "ProjectsSelected",
  name = "ProjectsName",
  pin = "ProjectsPin",
  tag = "ProjectsTag",
  git = "ProjectsGit",
  comment = "ProjectsComment",
}

local function define_highlights()
  local groups = {
    { HL.selected, "Visual" },
    { HL.name, "Title" },
    { HL.pin, "DiagnosticWarn" },
    { HL.tag, "Type" },
    { HL.git, "Comment" },
    { HL.comment, "Comment" },
  }
  for _, pair in ipairs(groups) do
    pcall(vim.api.nvim_set_hl, 0, pair[1], { link = pair[2], default = true })
  end
end

local function geometry(d)
  local columns = math.max(vim.o.columns, 24)
  local lines = math.max(vim.o.lines, 8)
  if d.layout == "split" then
    local height = tonumber(d.height) or 10
    return { height = math.max(math.floor(height <= 1 and lines * height or height), 1) }
  end
  local width = tonumber(d.width) or 0.62
  local height = tonumber(d.height) or 0.55
  local w = width <= 1 and math.floor(columns * width) or math.floor(width)
  local h = height <= 1 and math.floor(lines * height) or math.floor(height)
  return {
    width = math.max(math.floor(w), 20),
    height = math.max(math.floor(h), 3),
    columns = columns,
    lines = lines,
  }
end

local function row_context(handle, entry)
  return {
    current = entry.path == handle.current,
    git = handle.git_cache[entry.path],
    opens = handle.show_opens,
  }
end

local function query_matches(entry, query)
  if not query or query == "" then
    return true
  end
  local haystack = string.format("%s %s %s", entry.name or "", entry.path or "", table.concat(entry.tags or {}, " ")):lower()
  return haystack:find(query:lower(), 1, true) ~= nil
end

local function clamp_index(handle)
  local count = #handle.filtered
  if count == 0 then
    handle.index = 0
    return
  end
  if handle.index < 1 then
    handle.index = 1
  elseif handle.index > count then
    handle.index = count
  end
end

---Re-render the list buffer and its highlights.
---@param handle table
function M.render(handle)
  if not vim.api.nvim_buf_is_valid(handle.buf) then
    return
  end
  local lines = {}
  local rows = require("projects.ui.rows")
  local render_row = config().design.rows
  local marks = config().design.separators or { cursor = "> ", blank = "  ", field = " " }
  for index, entry in ipairs(handle.filtered) do
    local selected = index == handle.index
    if type(render_row) == "function" then
      local ok, produced = pcall(render_row, entry, row_context(handle, entry))
      local text = ok and tostring(produced) or rows.format(entry, row_context(handle, entry))
      lines[#lines + 1] = (selected and marks.cursor or marks.blank) .. text
    else
      lines[#lines + 1] = rows.cursor_line(entry, row_context(handle, entry), selected)
    end
  end
  if #lines == 0 then
    lines = { "  (no projects)" }
  end
  vim.bo[handle.buf].modifiable = true
  vim.api.nvim_buf_set_lines(handle.buf, 0, -1, false, lines)
  vim.bo[handle.buf].modifiable = false

  local namespace = vim.api.nvim_create_namespace("projects-selector")
  vim.api.nvim_buf_clear_namespace(handle.buf, namespace, 0, -1)
  if #lines > 0 and handle.index > 0 then
    pcall(vim.api.nvim_buf_set_extmark, handle.buf, namespace, handle.index - 1, 0, {
      line_hl_group = HL.selected,
    })
  end
  vim.api.nvim_win_set_cursor(handle.win, { math.max(handle.index, 1), 0 })

  if handle.preview_win and vim.api.nvim_win_is_valid(handle.preview_win) then
    M.render_preview(handle)
  end
end

---Preview pane body: README first, bounded tree otherwise.
---@param handle table
function M.render_preview(handle)
  if not handle.preview_win or not vim.api.nvim_win_is_valid(handle.preview_win) then
    return
  end
  local entry = handle.filtered[handle.index]
  local lines = entry and require("projects.ui.preview").lines(entry, handle.preview_opts) or {}
  if #lines == 0 then
    lines = { "(no preview)" }
  end
  vim.bo[handle.preview_buf].modifiable = true
  vim.api.nvim_buf_set_lines(handle.preview_buf, 0, -1, false, lines)
  vim.bo[handle.preview_buf].modifiable = false
end

---Current entry under the cursor, if any.
---@param handle table
---@return table|nil
function M.current_entry(handle)
  return handle.filtered[handle.index]
end

---Open one entry and close the window.
---@param handle table
---@param index integer|nil
function M.select(handle, index)
  if index then
    handle.index = index
  end
  local entry = M.current_entry(handle)
  M.close(handle)
  if entry and type(handle.on_select) == "function" then
    handle.on_select(entry)
  end
  return entry
end

---@param handle table
function M.close(handle)
  local wins = {}
  if handle.preview_win then
    wins[#wins + 1] = handle.preview_win
  end
  if handle.win then
    wins[#wins + 1] = handle.win
  end
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local buffers = {}
  if handle.preview_buf then
    buffers[#buffers + 1] = handle.preview_buf
  end
  if handle.buf then
    buffers[#buffers + 1] = handle.buf
  end
  for _, buf in ipairs(buffers) do
    if vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

---@param handle table
---@param text string
function M.set_filter(handle, text)
  handle.query = text
  handle.filtered = {}
  for _, entry in ipairs(handle.entries) do
    if query_matches(entry, text) then
      handle.filtered[#handle.filtered + 1] = entry
    end
  end
  handle.index = 1
  M.render(handle)
end

---@param handle table
---@param delta number
function M.move(handle, delta)
  if #handle.filtered == 0 then
    return
  end
  handle.index = handle.index + delta
  clamp_index(handle)
  M.render(handle)
end

local function refresh_entries(handle)
  local store = config().store_path and require("projects.store").instance() or nil
  if handle.refresh then
    local entries = handle.refresh()
    if type(entries) == "table" then
      handle.entries = entries
      M.set_filter(handle, handle.query or "")
    end
  elseif store then
    handle.entries = store:all()
    M.set_filter(handle, handle.query or "")
  end
end

local function dispatch_action(handle, action)
  local entry = M.current_entry(handle)
  if not entry then
    return
  end
  if type(handle.on_action) == "function" then
    handle.on_action(action, entry, handle)
  end
  refresh_entries(handle)
end

local function prompt_filter(handle)
  local ok, value = pcall(vim.fn.input, "Filter projects: ", handle.query or "")
  if not ok then
    return
  end
  M.set_filter(handle, value)
end

local function map(handle, lhs, callback, description)
  if type(lhs) ~= "string" or lhs == "" then
    return
  end
  vim.keymap.set("n", lhs, callback, {
    buffer = handle.buf,
    nowait = true,
    silent = true,
    desc = description,
  })
end

local function bind_keymaps(handle)
  local keys = design().keymaps
  local function each(name, callback)
    local binding = keys[name]
    if type(binding) == "string" then
      binding = { binding }
    end
    for _, lhs in ipairs(binding or {}) do
      map(handle, lhs, callback, "projects: " .. name)
    end
  end

  each("open", function()
    M.select(handle)
  end)
  each("close", function()
    M.close(handle)
  end)
  each("filter", function()
    prompt_filter(handle)
  end)
  each("preview", function()
    if handle.preview_win then
      if vim.api.nvim_win_is_valid(handle.preview_win) then
        pcall(vim.api.nvim_win_close, handle.preview_win, true)
        handle.preview_win = nil
      end
    else
      M.open_preview(handle)
    end
  end)
  for _, name in ipairs({ "pin", "tag", "note", "files", "tasks", "workspace", "delete" }) do
    each(name, function()
      dispatch_action(handle, name)
    end)
  end

  map(handle, "j", function()
    M.move(handle, 1)
  end, "projects: next")
  map(handle, "<Down>", function()
    M.move(handle, 1)
  end, "projects: next")
  map(handle, "k", function()
    M.move(handle, -1)
  end, "projects: previous")
  map(handle, "<Up>", function()
    M.move(handle, -1)
  end, "projects: previous")
  map(handle, "g", function()
    handle.index = 1
    M.render(handle)
  end, "projects: first")
  map(handle, "G", function()
    handle.index = #handle.filtered
    M.render(handle)
  end, "projects: last")
end

---Open the preview pane next to (or below) the selector.
---@param handle table
function M.open_preview(handle)
  local d = design()
  local preview_opts = vim.tbl_extend("force", config().preview, handle.preview_opts or {})
  handle.preview_opts = preview_opts
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "projects-preview"
  handle.preview_buf = buf

  local selector = vim.api.nvim_win_get_config(handle.win)
  if d.layout == "split" or selector.relative == "" then
    vim.cmd("belowright split")
    handle.preview_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(handle.preview_win, buf)
  else
    local width = math.max(math.floor(selector.width * (d.preview_ratio or 0.45)), 20)
    handle.preview_win = vim.api.nvim_open_win(buf, false, {
      relative = "editor",
      width = width,
      height = selector.height,
      row = selector.row,
      col = math.min(selector.col + selector.width + 2, math.max(vim.o.columns - width - 1, 0)),
      style = "minimal",
      border = d.border,
      title = " Preview ",
      title_pos = "center",
      zindex = (d.zindex or 60) + 1,
    })
  end
  pcall(function()
    vim.wo[handle.preview_win].winblend = d.winblend or 0
  end)
  M.render_preview(handle)
  return handle.preview_win
end

---Open the selector.
---@param entries table[]
---@param opts table|nil { on_select, on_action, title, current, git, preview, refresh, show_opens }
---@return table handle
function M.open(entries, opts)
  opts = opts or {}
  local d = design()
  define_highlights()

  local handle = {
    entries = entries or {},
    filtered = vim.deepcopy(entries or {}),
    index = 1,
    current = opts.current or vim.g.projects_current_path,
    git_cache = opts.git or {},
    show_opens = opts.show_opens ~= false,
    query = "",
    on_select = opts.on_select,
    on_action = opts.on_action,
    refresh = opts.refresh,
    preview_opts = opts.preview == false and { readme = false, tree = false } or opts.preview_opts,
  }
  handle.select = function(index)
    return M.select(handle, index)
  end
  handle.close = function()
    return M.close(handle)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "projects"
  handle.buf = buf

  local size = geometry(d)
  if d.layout == "split" then
    vim.cmd(string.format("%s %dnew", d.position or "botright", size.height))
    handle.win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(handle.win, buf)
    vim.wo[handle.win].winfixheight = true
  else
    local columns = size.columns
    local width, col = size.width, math.floor((columns - size.width) / 2)
    if d.preview and d.layout == "float" then
      local preview_width = math.floor(size.width * (d.preview_ratio or 0.45))
      width = math.max(size.width - preview_width - 2, 20)
      col = math.max(math.floor((columns - size.width) / 2), 0)
    end
    local row = d.layout == "dropdown" and 0 or math.floor((size.lines - size.height) / 2)
    handle.win = vim.api.nvim_open_win(buf, true, {
      relative = "editor",
      width = d.layout == "dropdown" and columns or width,
      height = size.height,
      row = row,
      col = d.layout == "dropdown" and 0 or col,
      style = "minimal",
      border = d.border,
      title = opts.title or d.title,
      title_pos = "center",
      zindex = d.zindex or 60,
    })
  end

  vim.wo[handle.win].cursorline = true
  vim.wo[handle.win].wrap = false
  pcall(function()
    vim.wo[handle.win].winblend = d.winblend or 0
  end)
  bind_keymaps(handle)
  M.render(handle)
  if d.preview then
    M.open_preview(handle)
  end
  require("projects.ui.rows").prefetch(handle.entries, function()
    if vim.api.nvim_buf_is_valid(buf) then
      M.render(handle)
    end
  end)
  return handle
end

return M
