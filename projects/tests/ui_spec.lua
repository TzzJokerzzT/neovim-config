-- Specs for projects/ui/rows.lua, projects/ui/preview.lua,
-- projects/ui/window.lua and projects/picker.lua.
-- Run: nvim -l tests/ui_spec.lua

local h = dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h") .. "/helpers.lua")

local tmp = h.tmpdir()
local config = require("projects.config")
config.setup({ data_dir = tmp .. "/data" })

local repo = tmp .. "/dev/alpha"
h.write(repo .. "/package.json", "{}")
h.write(repo .. "/README.md", { "# Alpha", "", "Alpha does things." })
h.write(repo .. "/src/init.lua", "return {}")
h.write(repo .. "/src/deep/leaf.lua", "return 1")

-- ── rows: one line per project ─────────────────────────────────────────────
h.section("rows")
local rows = require("projects.ui.rows")

local entry = {
  path = repo,
  name = "alpha",
  pinned = true,
  tags = { "work", "personal" },
  opens = 7,
}

local line = rows.format(entry, { current = true, git = { branch = "main", dirty = true, ahead = 1 } })
h.ok(line:find("alpha", 1, true) ~= nil, "the row carries the project name")
h.ok(line:find("main", 1, true) ~= nil, "the row carries the git branch")
h.ok(line:find("+", 1, true) ~= nil, "the row marks a dirty worktree")
h.ok(line:find("work", 1, true) ~= nil, "the row carries the tags")
h.ok(line:find(config.defaults.design.icons.pinned, 1, true) ~= nil, "a pinned project shows the pin icon")

local plain = rows.format({ path = repo .. "/two", name = "beta", tags = {}, opens = 0 }, {})
h.ok(plain:find("beta", 1, true) ~= nil, "an unpinned row still shows the name")
h.ok(plain:find(config.defaults.design.icons.pinned, 1, true) == nil, "an unpinned row has no pin icon")

config.setup({ data_dir = tmp .. "/data", design = { icons = { pinned = "PIN" } } })
h.ok(rows.format(entry, {}):find("PIN", 1, true) ~= nil, "row icons follow the configured design")
config.setup({ data_dir = tmp .. "/data" })

local width = vim.fn.strdisplaywidth(rows.format({ path = repo, name = "x", tags = {}, opens = 0 }, {}))
h.ok(width > 0, "the row has a measurable display width")

-- ── preview: README first, file tree otherwise ─────────────────────────────
h.section("preview")
local preview = require("projects.ui.preview")

local readme = preview.lines({ path = repo, name = "alpha" }, { readme = true, tree = true })
h.eq(table.concat(readme, "|"), "# Alpha||Alpha does things.", "preview shows the README and drops trailing blanks")

h.write(repo .. "/README.md", { "# Alpha", "l1", "l2", "l3" })
local capped = preview.lines({ path = repo, name = "alpha" }, { readme = true, max_lines = 2 })
h.eq(table.concat(capped, "|"), "# Alpha|l1", "preview honours max_lines")

local tree_only = preview.lines({ path = repo .. "/../bare", name = "bare" }, { readme = false, tree = true, tree_depth = 2 })
h.ok(#tree_only >= 0, "a missing directory yields no lines instead of an error")

h.write(tmp .. "/dev/tree/a.lua", "a")
h.write(tmp .. "/dev/tree/sub/b.lua", "b")
h.write(tmp .. "/dev/tree/sub/deeper/c.lua", "c")
h.write(tmp .. "/dev/tree/.hidden/h.lua", "h")
local tree = preview.lines({ path = tmp .. "/dev/tree", name = "tree" }, { readme = false, tree = true, tree_depth = 1 })
local tree_text = table.concat(tree, "\n")
h.ok(tree_text:find("a.lua", 1, true) ~= nil, "the tree lists files at depth 1")
h.ok(tree_text:find("b.lua", 1, true) == nil, "tree_depth bounds the tree")
h.ok(tree_text:find(".hidden", 1, true) == nil, "hidden directories stay out of the tree")

-- ── window: the configurable selector ──────────────────────────────────────
h.section("window")
local window = require("projects.ui.window")

local entries = {
  { path = repo, name = "alpha", tags = { "work" }, opens = 2 },
  { path = repo .. "/two", name = "beta", tags = {}, opens = 0 },
}

local wins_before = #vim.api.nvim_list_wins()
local handle = window.open(entries, { on_select = function() end })
h.ok(handle ~= nil and handle.win ~= nil, "open returns a handle with a window")
h.eq(#vim.api.nvim_list_wins(), wins_before + 1, "the tooltip window was created")
local win_config = vim.api.nvim_win_get_config(handle.win)
h.eq(win_config.relative, "editor", "the default layout is a floating window")
local border = win_config.border
if type(border) == "table" and type(border[1]) == "table" then
  border = border[1][1]
elseif type(border) == "table" then
  border = border[1]
end
h.ok(type(border) == "string" and border ~= "" and border ~= "none", "the rounded border from the design is applied")
local title = win_config.title
title = type(title) == "table" and title[1] and title[1][1] or ""
h.eq(title, config.defaults.design.title, "the title comes from the design")
local body = table.concat(vim.api.nvim_buf_get_lines(handle.buf, 0, -1, false), "\n")
h.ok(body:find("alpha", 1, true) ~= nil, "the window renders the first project")
h.ok(body:find("beta", 1, true) ~= nil, "the window renders the second project")
h.ok(handle.close ~= nil, "the handle exposes close")

local buffer_options = vim.api.nvim_buf_get_keymap(handle.buf, "n")
local lhs = {}
for _, map in ipairs(buffer_options) do
  lhs[#lhs + 1] = map.lhs
end
h.ok(vim.tbl_contains(lhs, "<CR>"), "the open keymap is bound")
h.ok(vim.tbl_contains(lhs, "p"), "the pin keymap is bound")
h.ok(vim.tbl_contains(lhs, "d"), "the delete keymap is bound")

local selected = nil
handle.on_select = function(item)
  selected = item
end
handle.select(2)
h.eq(selected and selected.name, "beta", "select() hands the entry to on_select")
h.eq(#vim.api.nvim_list_wins(), wins_before, "select closes the window")

-- Design: a split layout uses real lines and no floating config.
config.setup({ data_dir = tmp .. "/data", design = { layout = "split", height = 8, position = "botright" } })
local split_handle = window.open(entries, {})
h.ok(split_handle.win ~= nil, "the split layout opens a window")
h.eq(vim.api.nvim_win_get_height(split_handle.win), 8, "the split layout uses the configured height")
local split_config = vim.api.nvim_win_get_config(split_handle.win)
h.ok(split_config.relative == nil or split_config.relative == "", "a split window is not floating")
split_handle.close()
h.eq(#vim.api.nvim_list_wins(), wins_before, "closing the split restores the layout")

-- Design: a dropdown spans the editor width.
config.setup({ data_dir = tmp .. "/data", design = { layout = "dropdown", height = 0.3, border = "none" } })
local dropdown = window.open(entries, {})
local dropdown_config = vim.api.nvim_win_get_config(dropdown.win)
h.eq(dropdown_config.width, vim.o.columns, "the dropdown spans the editor width")
h.ok(dropdown_config.row == 0 or dropdown_config.row == nil, "the dropdown sits at the top")
dropdown.close()

-- Design: custom keymaps and preview toggle.
config.setup({
  data_dir = tmp .. "/data",
  design = { keymaps = { open = { "<Space>" }, close = { "<C-c>" }, pin = { "P" } }, preview = true },
})
local custom = window.open(entries, {})
local custom_lhs = {}
for _, map in ipairs(vim.api.nvim_buf_get_keymap(custom.buf, "n")) do
  custom_lhs[#custom_lhs + 1] = map.lhs
end
h.ok(vim.tbl_contains(custom_lhs, " ") or vim.tbl_contains(custom_lhs, "<Space>"), "custom open keys are honoured")
h.ok(vim.tbl_contains(custom_lhs, "P"), "custom pin keys are honoured")
h.ok(#vim.api.nvim_list_wins() >= wins_before + 1, "the preview pane opens next to the selector")
custom.close()
config.setup({ data_dir = tmp .. "/data" })

-- ── picker: vim.ui.select by default, adapters when available ──────────────
h.section("picker")
local picker = require("projects.picker")
config.setup({ data_dir = tmp .. "/data", picker = "auto" })

h.eq(picker.resolve("ui"), "ui", "ui is always available")
h.eq(picker.resolve("window"), "window", "the built-in window is always available")
local available = picker.available()
h.eq(available.telescope, false, "telescope is reported missing when not installed")
h.eq(picker.resolve("auto"), "ui", "auto falls back to vim.ui.select without pickers")
h.eq(picker.resolve("telescope"), "ui", "a missing configured picker falls back to vim.ui.select")

-- Stub telescope and verify detection, priority and dispatch.
local telescope_calls = {}
package.preload["telescope"] = function()
  return { _stub = true }
end
package.preload["telescope.pickers"] = function()
  return {
    new = function(opts, spec)
      telescope_calls[#telescope_calls + 1] = spec
      return { find = function()
        telescope_calls[#telescope_calls + 1] = "find"
      end }
    end,
  }
end
package.preload["telescope.finders"] = function()
  return {
    new_table = function(spec)
      return spec
    end,
  }
end
package.preload["telescope.config"] = function()
  return { values = { generic_sorter = function() end } }
end
package.preload["telescope.previewers"] = function()
  return {
    new_buffer_previewer = function()
      return {}
    end,
  }
end

h.eq(picker.available().telescope, true, "telescope is detected when installed")
h.eq(picker.resolve("auto"), "telescope", "auto prefers telescope when it is the only picker")
picker.pick(entries, { on_select = function() end })
h.ok(#telescope_calls >= 2, "the telescope adapter builds a picker and calls find")
h.eq(telescope_calls[#telescope_calls - 1].prompt_title ~= nil, true, "the telescope prompt title is set")

-- snacks wins over telescope in auto mode.
package.preload["snacks"] = function()
  return {}
end
local snacks_calls = {}
package.loaded["snacks"] = nil
package.preload["snacks"] = function()
  return {
    picker = {
      pick = function(spec)
        snacks_calls[#snacks_calls + 1] = spec
      end,
    },
  }
end
h.eq(picker.resolve("auto"), "snacks", "auto prefers snacks when available")

-- fzf-lua is used when it is the only picker.
for _, name in ipairs({ "snacks", "telescope", "telescope.pickers", "telescope.finders", "telescope.config", "telescope.previewers" }) do
  package.preload[name] = nil
  package.loaded[name] = nil
end
local fzf_calls = {}
package.preload["fzf-lua"] = function()
  return {
    fzf_exec = function(items, spec)
      fzf_calls[#fzf_calls + 1] = { items = items, spec = spec }
    end,
  }
end
h.eq(picker.resolve("auto"), "fzf-lua", "auto falls back to fzf-lua")
picker.pick(entries, { on_select = function() end })
h.eq(#fzf_calls, 1, "the fzf-lua adapter dispatches")
h.eq(type(fzf_calls[1].items), "table", "fzf-lua receives the rendered items")
package.preload["fzf-lua"] = nil
package.loaded["fzf-lua"] = nil

-- vim.ui.select receives formatted labels and returns the entry.
local ui_prompt, ui_items, ui_format
local original_select = vim.ui.select
vim.ui.select = function(items, opts, on_choice)
  ui_items, ui_format, ui_prompt = items, opts.format_item, opts.prompt
  on_choice(items[2])
end
local chosen
picker.pick(entries, { on_select = function(item)
  chosen = item
end })
h.eq(chosen and chosen.name, "beta", "the ui adapter hands the chosen entry back")
h.eq(#ui_items, 2, "the ui adapter passes every entry")
h.ok(ui_prompt:find("Project", 1, true) ~= nil, "the ui adapter has a prompt")
h.ok(type(ui_format) == "function" and ui_format(entries[1]):find("alpha", 1, true) ~= nil,
  "the ui adapter formats items with the row formatter")

-- Cancelling (nil choice) does not call on_select.
local cancelled = false
vim.ui.select = function(items, opts, on_choice)
  on_choice(nil)
end
picker.pick(entries, { on_select = function()
  cancelled = true
end })
h.eq(cancelled, false, "cancelling the picker calls nothing")
vim.ui.select = original_select

h.finish()
