-- Custom LSP overrides.
--
-- Biome: Override root_dir so the LSP server finds biome.json
-- in apps/web/ instead of the monorepo root (where it doesn't exist).
-- Without this, biome LSP attaches but doesn't emit diagnostics.
--
-- NOTE: Biome is auto-detected per project via plugins/project-tools.lua.
-- This root_dir override works together with that plugin to support monorepos.
--

local filesNames = { "javascript", "javascriptreact", "typescript", "typescriptreact", "vue", "astro" }

return {
  {
    "neovim/nvim-lspconfig",
    lazy = true,
    opts = {
      servers = {
        biome = {
          root_dir = function(bufnr, on_dir)
            local filename = vim.api.nvim_buf_get_name(bufnr)
            local biome_config = vim.fs.find({ "biome.json", "biome.jsonc" }, {
              path = filename,
              type = "file",
              limit = 1,
              upward = true,
            })[1]

            if biome_config then
              on_dir(vim.fn.fnamemodify(biome_config, ":h"))
            end
            -- No fallback: if biome.json not found, LSP does not attach
          end,
        },
        angularls = { enabled = false },
        eslint = { filetypes = filesNames },
      },
    },
  },
}
