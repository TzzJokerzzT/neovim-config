-- Project-aware formatter/linter auto-detection.
--
-- Detects which tooling stack each project uses and configures
-- Neovim accordingly:
--   - Biome:        biome.json / biome.jsonc
--   - ESLint+Prettier: .eslintrc* / eslint.config.* + .prettierrc*
--   - ESLint only:  .eslintrc* / eslint.config.* (no prettier config)
--   - Prettier only: .prettierrc* (no eslint config)
--
-- Formatter priority: Biome > Prettier.
-- LSP: Biome and ESLint are mutually exclusive per project.

---@param bufnr number
---@return string|nil root_dir  Project root if found, nil otherwise
local function find_project_root(bufnr)
  local filename = vim.api.nvim_buf_get_name(bufnr)
  if filename == "" then
    return nil
  end

  -- Search upward for biome.json, eslint config, or prettier config
  local config_files = {
    "biome.json",
    "biome.jsonc",
    "eslint.config.js",
    "eslint.config.mjs",
    "eslint.config.cjs",
    "eslint.config.ts",
    "eslint.config.mts",
    ".eslintrc",
    ".eslintrc.js",
    ".eslintrc.cjs",
    ".eslintrc.json",
    ".eslintrc.yml",
    ".eslintrc.yaml",
    ".prettierrc",
    ".prettierrc.js",
    ".prettierrc.cjs",
    ".prettierrc.json",
    ".prettierrc.yml",
    ".prettierrc.yaml",
    ".prettierrc.toml",
    "prettier.config.js",
    "prettier.config.cjs",
    "prettier.config.mjs",
  }

  local found = vim.fs.find(config_files, {
    path = filename,
    type = "file",
    limit = 1,
    upward = true,
  })[1]

  if found then
    return vim.fn.fnamemodify(found, ":h")
  end

  -- Fallback: use standard root markers
  local root_markers = {
    "package.json",
    "pnpm-lock.yaml",
    "yarn.lock",
    "package-lock.json",
    "bun.lock",
    "bun.lockb",
  }
  return vim.fs.root(bufnr, root_markers)
end

return {
  -- ── LSP: register Biome server ──────────────────────────────────────────
  {
    "neovim/nvim-lspconfig",
    lazy = true,
    opts = {
      servers = {
        -- Biome LSP (only attaches when biome.json exists in project root,
        -- thanks to the root_dir override in lsp-local-binaries.lua)
        biome = {},
      },
    },
  },

  -- ── Formatter: configure Conform per project ────────────────────────────
  {
    "stevearc/conform.nvim",
    optional = true,
    lazy = true,
    opts = function(_, opts)
      opts.formatters_by_ft = opts.formatters_by_ft or {}
      opts.formatters = opts.formatters or {}

      -- JavaScript/TypeScript formatters: Biome takes priority over Prettier
      local js_fts = {
        "javascript",
        "javascriptreact",
        "typescript",
        "typescriptreact",
        "vue",
        "svelte",
        "astro",
        "json",
        "jsonc",
        "css",
        "scss",
        "graphql",
      }

      for _, ft in ipairs(js_fts) do
        local list = opts.formatters_by_ft[ft] or {}
        local filtered = {}
        for _, name in ipairs(list) do
          if name ~= "biome-check" and name ~= "prettier" then
            table.insert(filtered, name)
          end
        end
        -- Biome-check first (mutually exclusive with Prettier via condition)
        table.insert(filtered, "biome-check")
        -- Prettier second (only runs when Biome is absent)
        table.insert(filtered, "prettier")
        opts.formatters_by_ft[ft] = filtered
      end

      -- Biome-check: ONLY run when biome.json exists in project root
      opts.formatters["biome-check"] = {
        condition = function(_, ctx)
          local root = find_project_root(ctx.buf)
          if not root then
            return false
          end
          return (vim.fn.filereadable(root .. "/biome.json") == 1 or vim.fn.filereadable(root .. "/biome.jsonc") == 1)
        end,
      }

      -- Prettier: ONLY run when biome.json does NOT exist
      -- (mutually exclusive with Biome)
      opts.formatters.prettier = {
        condition = function(_, ctx)
          local root = find_project_root(ctx.buf)
          if not root then
            return true -- no root found, let prettier try
          end
          return (vim.fn.filereadable(root .. "/biome.json") ~= 1 and vim.fn.filereadable(root .. "/biome.jsonc") ~= 1)
        end,
      }
    end,
  },

  -- ── LSP conflict resolution: stop ESLint when Biome is active ───────────
  {
    "neovim/nvim-lspconfig",
    lazy = true,
    opts = {
      setup = {
        biome = function()
          -- When Biome LSP attaches, stop ESLint to avoid duplicate
          -- diagnostics and formatting conflicts.
          vim.api.nvim_create_autocmd("LspAttach", {
            group = vim.api.nvim_create_augroup("biome_eslint_exclusive", { clear = true }),
            callback = function(args)
              local client = vim.lsp.get_client_by_id(args.data.client_id)
              if client and client.name == "biome" then
                -- Stop all eslint clients attached to this buffer
                local bufnr = args.buf
                for _, c in ipairs(vim.lsp.get_clients({ bufnr = bufnr, name = "eslint" })) do
                  vim.lsp.stop_client(c.id)
                end
              end
            end,
          })
        end,
      },
    },
  },
}
