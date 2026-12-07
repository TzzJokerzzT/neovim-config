-- Selector dispatch.
--
-- `vim.ui.select` is the only mandatory backend (S3). Telescope, fzf-lua and
-- snacks.nvim are used when they are installed and configured, and the
-- built-in window is always available as `picker = "window"`.

local M = {}

local PRIORITY = { "snacks", "telescope", "fzf-lua" }

local function config()
  return require("projects.config").get()
end

local function installed(name)
  local ok = pcall(require, name)
  return ok
end

---Which pickers can be used right now.
---@return table<string, boolean>
function M.available()
  return {
    ui = true,
    window = true,
    snacks = installed("snacks"),
    telescope = installed("telescope"),
    ["fzf-lua"] = installed("fzf-lua"),
  }
end

---Resolve a configured picker name to a backend that actually exists.
---@param name string|nil
---@return string
function M.resolve(name)
  name = name or config().picker or "ui"
  if name == "ui" or name == "window" then
    return name
  end
  if name == "auto" then
    for _, candidate in ipairs(PRIORITY) do
      if installed(candidate) then
        return candidate
      end
    end
    return "ui"
  end
  if installed(name) then
    return name
  end
  return "ui"
end

local function row_context()
  return { current = vim.g.projects_current_path, resolve_git = true }
end

local function label(entry)
  return require("projects.ui.rows").format(entry, row_context())
end

local function pick_ui(entries, opts)
  vim.ui.select(entries, {
    prompt = opts.prompt or " Projects ",
    format_item = function(entry)
      return label(entry)
    end,
  }, function(choice)
    if choice and type(opts.on_select) == "function" then
      opts.on_select(choice)
    end
  end)
end

local function pick_window(entries, opts)
  return require("projects.ui.window").open(entries, opts)
end

local function pick_telescope(entries, opts)
  local ok_pickers, pickers = pcall(require, "telescope.pickers")
  local ok_finders, finders = pcall(require, "telescope.finders")
  local ok_config, telescope_config = pcall(require, "telescope.config")
  if not (ok_pickers and ok_finders and ok_config) then
    return pick_ui(entries, opts)
  end

  local row = require("projects.ui.rows")
  local preview = require("projects.ui.preview")
  local spec = {
    prompt_title = opts.prompt or " Projects ",
    results_title = "Projects",
    preview_title = "Preview",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(entry)
        return {
          value = entry,
          display = row.format(entry, row_context()),
          ordinal = string.format("%s %s %s", entry.name, entry.path, table.concat(entry.tags or {}, " ")),
          path = entry.path,
        }
      end,
    }),
    sorter = telescope_config.values.generic_sorter(opts),
  }

  local ok_previewers, previewers = pcall(require, "telescope.previewers")
  if ok_previewers and previewers.new_buffer_previewer then
    local ok_previewer, previewer = pcall(previewers.new_buffer_previewer, {
      title = "Preview",
      define_preview = function(self, entry)
        local lines = preview.lines(entry.value, {})
        if #lines == 0 then
          lines = { "(no preview)" }
        end
        vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, lines)
      end,
    })
    if ok_previewer then
      spec.previewer = previewer
    end
  end

  local ok_new, picker = pcall(pickers.new, {}, spec)
  if not ok_new or not picker then
    return pick_ui(entries, opts)
  end
  local ok_find = pcall(picker.find, picker)
  if not ok_find then
    return pick_ui(entries, opts)
  end
  return picker
end

-- fzf-lua has no stable cross-version Lua previewer contract, so the preview is
-- a plain fzf preview command over the project path carried in the first field
-- of every item: the README when there is one, a bounded tree otherwise (S8).
local function fzf_preview_command()
  local preview = config().preview
  local limit = preview.max_lines or 200
  local parts = { "p={1}" }
  for _, name in ipairs(preview.readme_names or { "README.md" }) do
    parts[#parts + 1] = string.format('f="$p/%s"; if [ -f \"$f\" ]; then head -n %d \"$f\"; exit 0; fi', name, limit)
  end
  local depth = preview.tree_depth or 2
  parts[#parts + 1] = string.format(
    'find "$p" -mindepth 1 -maxdepth %d -not -path "*/.*" -not -path "*/node_modules/*" 2>/dev/null | head -n %d',
    depth,
    limit
  )
  return table.concat(parts, "; ")
end

local function pick_fzf(entries, opts)
  local ok_fzf, fzf = pcall(require, "fzf-lua")
  if not ok_fzf or type(fzf.fzf_exec) ~= "table" and type(fzf.fzf_exec) ~= "function" then
    return pick_ui(entries, opts)
  end
  local items, by_path, by_label = {}, {}, {}
  for index, entry in ipairs(entries) do
    local text = label(entry)
    items[index] = string.format("%s\t%s", entry.path, text)
    by_path[entry.path] = entry
    by_label[text] = entry
  end

  local function resolve(selected)
    local line = selected and selected[1]
    if type(line) ~= "string" then
      return nil
    end
    local path = line:match("^([^\t]+)\t")
    if path and by_path[path] then
      return by_path[path]
    end
    return by_label[line]
  end

  local ok_exec = pcall(fzf.fzf_exec, items, {
    prompt = opts.prompt or "Projects> ",
    fzf_opts = {
      ["--delimiter"] = "\t",
      ["--with-nth"] = "2..",
      ["--preview"] = fzf_preview_command(),
      ["--preview-window"] = "right:45%",
    },
    actions = {
      ["default"] = function(selected)
        local choice = resolve(selected)
        if choice and type(opts.on_select) == "function" then
          opts.on_select(choice)
        end
      end,
    },
  })
  if not ok_exec then
    return pick_ui(entries, opts)
  end
end

local function pick_snacks(entries, opts)
  local ok_snacks, snacks = pcall(require, "snacks")
  if not ok_snacks or not snacks.picker or type(snacks.picker.pick) ~= "function" then
    return pick_ui(entries, opts)
  end
  local items = {}
  for _, entry in ipairs(entries) do
    items[#items + 1] = { entry = entry, text = label(entry) }
  end
  local ok_pick = pcall(snacks.picker.pick, {
    title = opts.prompt or "Projects",
    items = items,
    format = function(item)
      return { { item.text } }
    end,
    confirm = function(picker, item)
      picker:close()
      if item and item.entry and type(opts.on_select) == "function" then
        opts.on_select(item.entry)
      end
    end,
    preview = function(ctx)
      local lines = require("projects.ui.preview").lines(ctx.item.entry, {})
      ctx.preview:set_lines(lines)
    end,
  })
  if not ok_pick then
    return pick_ui(entries, opts)
  end
end

local BACKENDS = {
  ui = pick_ui,
  window = pick_window,
  telescope = pick_telescope,
  ["fzf-lua"] = pick_fzf,
  snacks = pick_snacks,
}

---Open the best available selector for `entries`.
---@param entries table[]
---@param opts table|nil { picker, prompt, on_select, ... }
---@return any handle the backend returned, when it returns one
function M.pick(entries, opts)
  opts = vim.tbl_deep_extend("force", config().picker_options or {}, opts or {})
  if not entries or #entries == 0 then
    vim.notify("[projects] no projects to show", vim.log.levels.INFO)
    return nil
  end
  -- Warm the branch information for the next open without blocking this one.
  require("projects.ui.rows").prefetch(entries)
  local backend = M.resolve(opts.picker)
  local fn = BACKENDS[backend] or pick_ui
  local ok, result = pcall(fn, entries, opts)
  if not ok then
    vim.notify(string.format("[projects] %s picker failed: %s", backend, result), vim.log.levels.WARN)
    return pick_ui(entries, opts)
  end
  return result
end

return M
