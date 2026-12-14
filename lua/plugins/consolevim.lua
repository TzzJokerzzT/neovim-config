-- Local plugin: consolevim (Console Ninja-like live inline runtime logger).

return {
  {
    dir = vim.fn.stdpath("config") .. "/consolevim",
    name = "consolevim",
    lazy = true,
    cmd = {
      "ConsoleVimStart",
      "ConsoleVimStop",
      "ConsoleVimRun",
      "ConsoleVimBrowser",
      "ConsoleVimInspect",
      "ConsoleVimViewer",
      "ConsoleVimClear",
      "ConsoleVimClearFile",
      "ConsoleVimToggle",
      "ConsoleVimStatus",
    },
    keys = {
      {
        "<leader>ns",
        function()
          local server = require("consolevim.server")
          if server.is_running() then
            vim.cmd("ConsoleVimStop")
          else
            vim.cmd("ConsoleVimStart")
          end
        end,
        desc = "ConsoleVim: Start / Stop Server",
      },
      { "<leader>nr", "<cmd>ConsoleVimRun<cr>", desc = "ConsoleVim: Run Script / File" },
      { "<leader>nb", "<cmd>ConsoleVimBrowser<cr>", desc = "ConsoleVim: Browser CDP Bridge" },
      { "<leader>ni", "<cmd>ConsoleVimInspect<cr>", desc = "ConsoleVim: Inspect Line" },
      { "<leader>nl", "<cmd>ConsoleVimViewer<cr>", desc = "ConsoleVim: Toggle Log Viewer" },
      { "<leader>nc", "<cmd>ConsoleVimClear<cr>", desc = "ConsoleVim: Clear All Logs" },
      { "<leader>nt", "<cmd>ConsoleVimToggle<cr>", desc = "ConsoleVim: Toggle Inline Logs" },
      { "<leader>nS", "<cmd>ConsoleVimStatus<cr>", desc = "ConsoleVim: Status" },
    },
    config = function()
      require("consolevim").setup()
    end,
  },
}
