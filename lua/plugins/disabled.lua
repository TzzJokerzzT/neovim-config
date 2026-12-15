return {
  -- Single explorer: f:st owns directory navigation. Snacks' tree explorer would
  -- otherwise be auto-enabled as the default explorer by LazyVim's
  -- `get_defaults` once no explorer extra is listed in `lazyvim.json`.
  {
    "folke/snacks.nvim",
    opts = { explorer = { enabled = false } },
  },

  -- Disabled bufferline
  {
    "akinsho/bufferline.nvim",
    enabled = false,
  },

  -- Oil (replaced by f:st as default file explorer)
  {
    "stevearc/oil.nvim",
    enabled = false,
  },

  -- Sidekick
  {
    "folke/sidekick.nvim",
    enabled = false,
  },

  -- Summon
  { "salkhalil/summon.nvim", enabled = false },
}
