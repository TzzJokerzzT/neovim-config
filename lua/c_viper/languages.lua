-- Language-specific highlights for the c_viper colorscheme.
--
-- Modern Neovim highlights treesitter captures (`@keyword`, `@function.method`)
-- and LSP semantic tokens (`@lsp.type.*`) instead of the legacy vim groups, so
-- the palette has to be mapped onto those names here. This module only applies
-- highlights; it never clears or reloads the scheme, and never calls
-- `c_viper.setup()` (doing so used to recurse until the Lua stack overflowed).
local M = {}

function M.setup()
  local c = require("c_viper").colors

  local groups = {
    -- Treesitter: variables and identifiers
    ["@variable"] = { fg = c.fg },
    ["@variable.builtin"] = { fg = c.light_purple, italic = true },
    ["@variable.parameter"] = { fg = c.fg_alt },
    ["@variable.parameter.builtin"] = { fg = c.light_purple },
    ["@variable.member"] = { fg = c.property_cyan },

    -- Treesitter: constants, numbers, booleans
    ["@constant"] = { fg = c.constant_orange },
    ["@constant.builtin"] = { fg = c.number_cyan },
    ["@constant.macro"] = { fg = c.viper_white },
    ["@number"] = { fg = c.number_cyan },
    ["@number.float"] = { fg = c.number_cyan },
    ["@boolean"] = { fg = c.number_cyan },

    -- Treesitter: strings and characters
    ["@string"] = { fg = c.string_green },
    ["@string.documentation"] = { fg = c.string_green, italic = true },
    ["@string.escape"] = { fg = c.cyber_green, bold = true },
    ["@string.regexp"] = { fg = c.warning_orange },
    ["@string.special"] = { fg = c.cyber_green },
    ["@string.special.symbol"] = { fg = c.constant_orange },
    ["@string.special.url"] = { fg = c.deep_blue, underline = true },
    ["@character"] = { fg = c.string_green },
    ["@character.special"] = { fg = c.electric_red },

    -- Treesitter: functions and methods
    ["@function"] = { fg = c.function_yellow, bold = true },
    ["@function.call"] = { fg = c.function_yellow },
    ["@function.builtin"] = { fg = c.method_orange },
    ["@function.macro"] = { fg = c.viper_white },
    ["@function.method"] = { fg = c.method_orange },
    ["@function.method.call"] = { fg = c.method_orange },
    ["@constructor"] = { fg = c.type_magenta },
    ["@operator"] = { fg = c.deep_blue },

    -- Treesitter: keywords
    ["@keyword"] = { fg = c.keyword_blue, bold = true },
    ["@keyword.function"] = { fg = c.keyword_blue, bold = true },
    ["@keyword.operator"] = { fg = c.keyword_blue },
    ["@keyword.import"] = { fg = c.viper_white, bold = true },
    ["@keyword.return"] = { fg = c.electric_red, bold = true },
    ["@keyword.exception"] = { fg = c.danger_red, bold = true },
    ["@keyword.conditional"] = { fg = c.keyword_blue, bold = true },
    ["@keyword.repeat"] = { fg = c.keyword_blue, bold = true },
    ["@keyword.storage"] = { fg = c.type_magenta, bold = true },
    ["@keyword.directive"] = { fg = c.viper_white },
    ["@keyword.directive.define"] = { fg = c.viper_white, bold = true },

    -- Treesitter: types
    ["@type"] = { fg = c.type_magenta, bold = true },
    ["@type.builtin"] = { fg = c.type_magenta },
    ["@type.definition"] = { fg = c.type_magenta },
    ["@type.qualifier"] = { fg = c.keyword_blue, bold = true },
    ["@attribute"] = { fg = c.warning_orange },
    ["@attribute.builtin"] = { fg = c.warning_orange },
    ["@namespace"] = { fg = c.keyword_blue },
    ["@module"] = { fg = c.keyword_blue },
    ["@label"] = { fg = c.keyword_blue },

    -- Treesitter: comments
    ["@comment"] = { fg = c.light_gray, italic = true },
    ["@comment.documentation"] = { fg = c.cyber_green, italic = true },
    ["@comment.error"] = { fg = c.danger_red, bold = true },
    ["@comment.warning"] = { fg = c.warning_orange, bold = true },
    ["@comment.todo"] = { fg = c.warning_orange, bg = c.bg_highlight, bold = true },
    ["@comment.note"] = { fg = c.cyber_green, bold = true },

    -- Treesitter: punctuation and delimiters
    ["@punctuation.delimiter"] = { fg = c.fg_alt },
    ["@punctuation.bracket"] = { fg = c.fg_alt },
    ["@punctuation.special"] = { fg = c.deep_blue, bold = true },

    -- Treesitter: markup (markdown, help, rst)
    ["@markup.strong"] = { fg = c.warning_orange, bold = true },
    ["@markup.italic"] = { fg = c.light_purple, italic = true },
    ["@markup.strikethrough"] = { fg = c.med_gray, strikethrough = true },
    ["@markup.underline"] = { underline = true },
    ["@markup.heading"] = { fg = c.electric_red, bold = true },
    ["@markup.heading.1"] = { fg = c.electric_red, bold = true },
    ["@markup.heading.2"] = { fg = c.warning_orange, bold = true },
    ["@markup.heading.3"] = { fg = c.function_yellow, bold = true },
    ["@markup.link"] = { fg = c.deep_blue, underline = true },
    ["@markup.link.label"] = { fg = c.property_cyan },
    ["@markup.link.url"] = { fg = c.deep_blue, underline = true },
    ["@markup.raw"] = { fg = c.string_green },
    ["@markup.raw.block"] = { fg = c.string_green },
    ["@markup.list"] = { fg = c.electric_red },
    ["@markup.list.checked"] = { fg = c.cyber_green },
    ["@markup.list.unchecked"] = { fg = c.med_gray },
    ["@markup.quote"] = { fg = c.light_gray, italic = true },

    -- Treesitter: diffs, tags, embedded languages
    ["@diff.plus"] = { fg = c.cyber_green },
    ["@diff.minus"] = { fg = c.danger_red },
    ["@diff.delta"] = { fg = c.warning_orange },
    ["@tag"] = { fg = c.html_tag_blue, bold = true },
    ["@tag.builtin"] = { fg = c.html_tag_blue },
    ["@tag.attribute"] = { fg = c.jsx_attr_green },
    ["@tag.delimiter"] = { fg = c.html_tag_blue },
    ["@none"] = {},

    -- LSP semantic tokens, so tsserver/lua_ls colours match treesitter
    ["@lsp.type.class"] = { fg = c.type_magenta },
    ["@lsp.type.enum"] = { fg = c.type_magenta },
    ["@lsp.type.enumMember"] = { fg = c.constant_orange },
    ["@lsp.type.interface"] = { fg = c.type_magenta },
    ["@lsp.type.struct"] = { fg = c.type_magenta },
    ["@lsp.type.typeParameter"] = { fg = c.type_magenta },
    ["@lsp.type.function"] = { fg = c.function_yellow },
    ["@lsp.type.method"] = { fg = c.method_orange },
    ["@lsp.type.parameter"] = { fg = c.fg_alt },
    ["@lsp.type.property"] = { fg = c.property_cyan },
    ["@lsp.type.variable"] = { fg = c.fg },
    ["@lsp.type.namespace"] = { fg = c.keyword_blue },
    ["@lsp.type.type"] = { fg = c.type_magenta },
    ["@lsp.type.macro"] = { fg = c.viper_white },
    ["@lsp.mod.deprecated"] = { strikethrough = true },
    ["@lsp.typemod.variable.readonly"] = { fg = c.constant_orange },
    ["LspInlayHint"] = { fg = c.med_gray, bg = c.bg_highlight, italic = true },
    ["LspCodeLens"] = { fg = c.med_gray, italic = true },

    -- Legacy vim groups used by older syntax files
    htmlTagName = { fg = c.html_tag_blue, bold = true },
    htmlEndTag = { fg = c.html_tag_blue, bold = true },
    htmlTagN = { fg = c.html_tag_blue, bold = true },
    htmlArg = { fg = c.jsx_attr_green },
    htmlTag = { fg = c.html_tag_blue },
    jsxTagName = { fg = c.html_tag_blue, bold = true },
    jsxComponentName = { fg = c.type_magenta, bold = true },
    jsxAttrib = { fg = c.jsx_attr_green },
    jsxString = { fg = c.jsx_prop_purple },
    jsxExpressionContainer = { fg = c.jsx_prop_purple },
    jsxCloseTagName = { fg = c.html_tag_blue },
    jsonKeyword = { fg = c.property_cyan },
    jsonQuote = { fg = c.med_gray },
    typescriptLabel = { fg = c.keyword_blue },
    yamlField = { fg = c.property_cyan },
    tomlTable = { fg = c.type_magenta, bold = true },
    markdownH1 = { fg = c.electric_red, bold = true },
    markdownH2 = { fg = c.warning_orange, bold = true },
    markdownH3 = { fg = c.function_yellow, bold = true },
    markdownCode = { fg = c.string_green },
    markdownCodeBlock = { fg = c.string_green },
  }

  for group, hl in pairs(groups) do
    vim.api.nvim_set_hl(0, group, hl)
  end
end

return M
