return {
  {
    "luckasRanarison/tailwind-tools.nvim",
    name = "tailwind-tools",
    build = ":UpdateRemotePlugins",
    ft = { "html", "css", "scss", "javascriptreact", "typescriptreact", "astro", "svelte", "vue" },
    cmd = {
      "TailwindSort",
      "TailwindConcealToggle",
      "TailwindColorToggle",
      "TailwindNextClass",
      "TailwindPrevClass",
    },
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      { "nvim-telescope/telescope.nvim", optional = true },
      { "neovim/nvim-lspconfig", optional = true },
    },
    lazy = true,
    opts = {},
  },
}
