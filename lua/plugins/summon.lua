return {
  -- Summon
  {
    "salkhalil/summon.nvim",
    opts = {},
    config = function()
      require("summon").setup({
        -- Global defaults (apply to all commands unless overridden)
        width = 0.85,
        height = 0.85,
        border = "rounded",
        close_keymap = "<Esc><Esc>",
        highlights = {
          float = { bg = nil },
          border = { fg = "#0099cc", bg = nil },
          title = { fg = "#fdfcfe", bg = "#0099cc", bold = true },
        },
        -- Colors accept hex strings ("#282828") or integers (0x282828)
        terminal_passthrough_keys = { "<C-o>", "<C-i>" }, -- keys passed to terminal apps

        -- Named commands
        commands = {
          terminal = {
            type = "terminal", -- or "file"
            command = "zellij", -- command to run (for "terminal" type) or file to open (for "file" type)
            title = " Terminal   ",
            keymap = "<C-e>",
          },
          opencode = {
            type = "terminal", -- or "file"
            command = "opencode",
            title = " Opencode   ",
            keymap = "<leader>o",
          },
          gentle_shell = {
            type = "terminal", -- or "file"
            command = "gentle-shell",
            title = " Gentle-Shell   ",
            keymap = "<leader>G",
          },
        },
      })
    end,
  },
}
