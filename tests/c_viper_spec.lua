-- Specs for the c_viper colorscheme (colors/c_viper.lua, lua/c_viper/*.lua).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/c_viper_spec.lua
--
-- Everything is asserted through the public interface: `:colorscheme c_viper`,
-- `c_viper.setup()` and the `nvim_get_hl` API. Nothing here reads module
-- internals beyond the palette table the scheme itself exports.

-- Resolve the scheme from this checkout, before anything else on the runtimepath.
vim.opt.rtp:prepend(vim.fn.getcwd())

local failures, total = {}, 0

local function trim(s)
  return (tostring(s):gsub("^%s*\n", ""):gsub("%s*$", ""))
end

local function eq(actual, expected, name)
  total = total + 1
  if trim(actual) == trim(expected) then
    return true
  end
  failures[#failures + 1] = string.format(
    "%s\n  --- expected ---\n%s\n  --- actual ---\n%s",
    name,
    trim(expected),
    trim(actual)
  )
  return false
end

local function ok(cond, name, detail)
  total = total + 1
  if cond then
    return true
  end
  failures[#failures + 1] = detail and (name .. "\n  --- detail ---\n" .. trim(detail)) or name
  return false
end

local function hex(color)
  return tonumber(color:sub(2), 16)
end

local function hl(name)
  return vim.api.nvim_get_hl(0, { name = name, link = false })
end

local function has_any_color(name)
  local h = hl(name)
  return h.fg ~= nil or h.bg ~= nil or h.sp ~= nil
end

local c_viper = require("c_viper")
local c = c_viper.colors

-- ── R1: the scheme loads ──────────────────────────────────────────────────
-- `languages.lua` used to be a copy of `init.lua` whose setup() called itself,
-- so loading the scheme raised "stack overflow" and no highlight was applied.
do
  local loaded, load_err = pcall(vim.cmd.colorscheme, "c_viper")
  ok(loaded, "R1 `:colorscheme c_viper` loads without error", tostring(load_err))
  eq(vim.g.colors_name, "c_viper", "R1 the scheme registers its name")
  eq(vim.o.background, "dark", "R1 the scheme is a dark scheme")

  local langs_ok, langs_err = pcall(require("c_viper.languages").setup)
  ok(langs_ok, "R1 c_viper.languages.setup() does not recurse", tostring(langs_err))
  local plugins_ok, plugins_err = pcall(require("c_viper.plugins").setup)
  ok(plugins_ok, "R1 c_viper.plugins.setup() runs without error", tostring(plugins_err))
end

-- ── R2: transparency is an option, not a one-way mutation ─────────────────
do
  c_viper.setup({ transparent = true })
  eq(c.bg, "#0a0a0f", "R2 a transparent setup leaves palette.bg untouched")
  eq(c.bg_alt, "#111118", "R2 a transparent setup leaves palette.bg_alt untouched")
  ok(hl("Normal").bg == nil, "R2 transparent Normal has no background")

  c_viper.setup({ transparent = false })
  ok(
    hl("Normal").bg == hex(c.bg),
    "R2 transparent = false restores the palette background on Normal",
    vim.inspect(hl("Normal"))
  )
  ok(
    hl("Pmenu").bg == hex(c.bg_alt),
    "R2 transparent = false restores the palette background on Pmenu",
    vim.inspect(hl("Pmenu"))
  )

  c_viper.setup({ transparent = true })
  ok(hl("Normal").bg == nil, "R2 switching back to transparent clears the background again")
  ok(
    hl("Pmenu").bg == nil,
    "R2 switching back to transparent clears the highlight background again",
    vim.inspect(hl("Pmenu"))
  )
end

-- ── R3: text drawn on an accent keeps a readable foreground ───────────────
-- These groups put light text on a solid colour block. Their foreground is the
-- dark palette background, which must stay a real colour even when transparent.
do
  local on_accent = { "Search", "IncSearch", "CurSearch", "Visual", "PmenuSel", "TabLineSel" }
  for _, group in ipairs(on_accent) do
    ok(
      hl(group).fg == hex(c.bg),
      ("R3 %s keeps the dark foreground on its accent background"):format(group),
      vim.inspect(hl(group))
    )
  end
  ok(
    hl("TabLineSel").bg == hex(c.viper_white),
    "R3 TabLineSel keeps its light background",
    vim.inspect(hl("TabLineSel"))
  )
  ok(
    hl("Cursor").fg == hex(c.bg),
    "R3 Cursor keeps a dark foreground over its block",
    vim.inspect(hl("Cursor"))
  )
end

-- ── R4: plugin groups are defined, never cleared ──────────────────────────
-- `plugins.lua` referenced palette keys that did not exist (`electric_blue`,
-- `viper_purple`). `{ fg = nil }` is `{}`, and nvim_set_hl clears a group with
-- an empty table, so those integrations silently lost their colours.
do
  local plugin_groups = {
    "LspReferenceText",
    "DiagnosticInfo",
    "DiagnosticUnderlineInfo",
    "TelescopeNormal",
    "TelescopeBorder",
    "TelescopeSelection",
    "TelescopeResultsTitle",
    "TelescopePromptTitle",
    "GitSignsAdd",
    "NvimTreeNormal",
    "NvimTreeRootFolder",
    "lualine_a_normal",
    "lualine_a_visual",
    "lualine_b_normal",
    "lualine_c_normal",
    "WhichKey",
    "WhichKeyGroup",
    "WhichKeySeparator",
    -- WhichKeyFloat is deliberately left to the transparency plugin, so it has
    -- no colour of its own while the scheme is transparent.
    "IblIndent",
    "IblScope",
    "CmpItemAbbrMatch",
    "CmpItemKindModule",
    "NotifyINFOBorder",
    "NotifyTRACEBorder",
    "NotifyTRACETitle",
  }
  for _, group in ipairs(plugin_groups) do
    ok(has_any_color(group), ("R4 %s has a colour set"):format(group), vim.inspect(hl(group)))
  end

  ok(
    hl("lualine_a_normal").bg == hex(c.deep_blue),
    "R4 lualine normal mode block uses the palette blue",
    vim.inspect(hl("lualine_a_normal"))
  )
  ok(
    hl("TelescopeSelection").bg == hex(c.light_purple),
    "R4 Telescope selection uses the palette purple",
    vim.inspect(hl("TelescopeSelection"))
  )
  ok(
    hl("WhichKeySeparator").fg == hex(c.cyber_green),
    "R4 WhichKeySeparator (correct spelling) is themed",
    vim.inspect(hl("WhichKeySeparator"))
  )
end

-- ── R5: treesitter captures use the palette ───────────────────────────────
do
  local captures = {
    ["@keyword"] = c.keyword_blue,
    ["@keyword.return"] = c.electric_red,
    ["@string"] = c.string_green,
    ["@number"] = c.number_cyan,
    ["@function"] = c.function_yellow,
    ["@function.method"] = c.method_orange,
    ["@type"] = c.type_magenta,
    ["@variable.member"] = c.property_cyan,
    ["@constant"] = c.constant_orange,
    ["@comment"] = c.light_gray,
    ["@tag"] = c.html_tag_blue,
    ["@tag.attribute"] = c.jsx_attr_green,
    ["@lsp.type.property"] = c.property_cyan,
  }
  for group, expected in pairs(captures) do
    ok(
      hl(group).fg == hex(expected),
      ("R5 %s carries its palette colour"):format(group),
      ("expected %s, got %s"):format(expected, vim.inspect(hl(group)))
    )
  end
end

-- ── R6: repeated setup is idempotent ──────────────────────────────────────
do
  local before_keyword = hl("@keyword").fg
  local before_normal_fg = hl("Normal").fg
  local repeated, repeat_err = pcall(function()
    c_viper.setup({})
    c_viper.setup({})
    vim.cmd.colorscheme("c_viper")
  end)
  ok(repeated, "R6 three further setups run without error", tostring(repeat_err))
  ok(
    hl("@keyword").fg == before_keyword,
    "R6 repeated setup keeps the treesitter colours stable",
    vim.inspect(hl("@keyword"))
  )
  ok(
    hl("Normal").fg == before_normal_fg,
    "R6 repeated setup keeps the editor foreground stable",
    vim.inspect(hl("Normal"))
  )
end

-- ── summary ───────────────────────────────────────────────────────────────
if #failures > 0 then
  print(("\n%d/%d checks failed\n"):format(#failures, total))
  for _, f in ipairs(failures) do
    print("✗ " .. f .. "\n")
  end
  os.exit(1)
end

print(("all %d checks passed"):format(total))
os.exit(0)
