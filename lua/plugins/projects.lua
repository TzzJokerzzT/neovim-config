-- Local plugin: a project manager with detection, an atomic registry, sessions,
-- scopes, tasks, git decoration and optional pickers.
--
-- Kept out of the startup path on purpose: nothing is required, scanned or
-- detected until one of these commands, keys or the API is used.

return {
  {
    dir = vim.fn.stdpath("config") .. "/projects",
    name = "projects",
    lazy = true,
    cmd = {
      "Projects",
      "ProjectAdd",
      "ProjectRemove",
      "ProjectScan",
      "ProjectPin",
      "ProjectTag",
      "ProjectFiles",
      "ProjectNote",
      "ProjectTodo",
      "ProjectTask",
      "ProjectWorkspace",
      "ProjectSession",
    },
    keys = {
      { "<leader>Pp", "<cmd>Projects<cr>", desc = "Projects: select" },
      { "<leader>Pa", "<cmd>ProjectAdd<cr>", desc = "Projects: add current" },
      { "<leader>Ps", "<cmd>ProjectScan<cr>", desc = "Projects: scan folders" },
      { "<leader>Pt", "<cmd>ProjectTask<cr>", desc = "Projects: run a task" },
      { "<leader>Pf", "<cmd>ProjectFiles<cr>", desc = "Projects: pinned files" },
      { "<leader>Pn", "<cmd>ProjectNote<cr>", desc = "Projects: notes" },
      { "<leader>Pw", "<cmd>ProjectWorkspace<cr>", desc = "Projects: workspaces" },
    },
    config = function()
      require("projects").setup({
        -- Everything below is optional; these are the shipped defaults.
        -- scope = "global",            -- global | tab | window
        -- picker = "ui",               -- ui | window | telescope | fzf-lua | snacks | auto
        -- auto_switch = false,         -- opt-in BufEnter cwd follow
        -- scan = { paths = { "~/dev" }, depth = 4 },
        -- hooks = { on_enter = {}, on_leave = {} },
        -- local_config = { trust = "ask" },
        -- statusline = { format = "{icon} {name}" },
      })
    end,
  },
}
