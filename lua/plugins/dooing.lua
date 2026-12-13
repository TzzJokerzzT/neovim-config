return {
  "atiladefreitas/dooing",
  lazy = true,
  config = function()
    require("dooing").setup({
      -- your custom config here (optional)
      ui = { style = "modern" },
      window = {
        dimensions = function()
          return {
            width = math.max(40, math.floor(vim.o.columns * 0.4)),
            height = math.max(10, math.floor(vim.o.lines * 0.6)),
          }
        end,
      },
      due_notifications = {
        enabled = true, -- Master switch for due notifications
        on_startup = true, -- Show notification when Neovim starts
        on_open = true, -- Show notification when opening todo windows
      },
    })
  end,
}
