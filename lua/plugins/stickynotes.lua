return {
  -- Sticky Notes
  {
    "Sou1lah/Sticky-Notes-for-Nvim-",
    event = "VeryLazy",
    layz = true,
    config = function()
      vim.g.sticky_notes_lazy_loaded = true
      require("sticky-notes").setup({
        keymaps = true,
      })
    end,
    keys = {
      { "<leader>mn", "<cmd>StickyNote<cr>", desc = "Open Sticky Note" },
      { "<leader>ms", "<cmd>StickyNotePicker<cr>", desc = "Browse Sticky Notes" },
    },
  },
}
