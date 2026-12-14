-- JavaScript/TypeScript debugging: pwa-node adapter + configurations.
--
-- LazyVim's dap.core extra owns nvim-dap, dap-ui, virtual text and the
-- <leader>d* keys. `init` runs before nvim-dap loads; setup() requires `dap`,
-- which makes lazy.nvim load nvim-dap (and its lang.typescript adapter setup)
-- first, and then replaces the adapter and configurations with the mason-path
-- definition from lua/lib/dapjs.lua.
--
-- <leader>ds is bound to mini-surround "Remove wrapper" in lua/config/keymaps.lua,
-- which shadows dap.core's session key, so the session action gets <leader>dS.
return {
  {
    "mfussenegger/nvim-dap",
    lazy = true,
    init = function()
      require("lib.dapjs").setup()
    end,
    keys = {
      {
        "<leader>dS",
        function()
          require("dap").session()
        end,
        desc = "Debug: session",
      },
    },
  },
}
