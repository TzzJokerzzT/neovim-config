-- f:st (fs) inside Neovim: browse in a floating terminal, accept a file, and it
-- opens here instead of in some other editor window.
--
-- The bridge itself lives outside the plugin system, in lua/lib/fist.lua and
-- scripts/fist-open, because it depends on a contract verified against the real
-- binary (fs --opener receives one argument: the absolute path) rather than on a
-- plugin API. Specs: tests/fist_spec.lua.
--
-- Inside fs, f:st's own keys reach every pane: ctrl-f find, ctrl-r search,
-- ctrl-g history, ctrl-z / alt-z to walk the pane stack, alt-h for help.

-- Window style for the f:st float.
--
-- Uncommenting or editing a line below customizes the float; anything left
-- commented out falls back to the snacks `terminal` style default.
-- Authoritative list: snacks.nvim `lua/snacks/win.lua` (`snacks.win.Config`).
--
-- Styling matches the rounded, opaque float style (`border = "rounded"`,
-- `max_width = 100`, `max_height = 30`).
local win = {
  border = "rounded", -- "none"|"single"|"double"|"solid"|"shadow"|"bold"|"rounded"|"top"|"right"|"bottom"|"left"|"top_bottom"|"hpad"|"vpad"; an array of 8 strings draws a custom border
  -- title = " f:st ", -- string, drawn on the top edge
  title_pos = "center", -- "left"|"center"|"right"
  footer = "Looking Files", -- string, drawn on the bottom edge
  -- footer_pos = "center", -- "left"|"center"|"right"
  -- width = 0.9, -- number, < 1 is relative to the editor, 0 is full width
  -- height = 0.9, -- number, < 1 is relative to the editor, 0 is full height
  min_width = 60, -- number
  max_width = 100, -- number
  min_height = 10, -- number
  max_height = 30, -- number
  position = "float", -- "float"|"bottom"|"top"|"left"|"right"|"current"
  -- backdrop = 60, -- opacity 0-100, or false for no backdrop
  -- col = 0.5, -- number, < 1 is relative, unset means centered
  -- row = 0.5, -- number, < 1 is relative, unset means centered
  -- zindex = 50, -- number, stacking order
  -- wo = { -- :help vim.wo window options
  --   winblend = 0, -- number 0-100, 0 is fully opaque
  --   wrap = false, -- boolean
  --   number = false, -- boolean
  --   signcolumn = "no", -- "yes"|"auto"|"no"|"number"|"auto:1-9"|...
  --   cursorline = false, -- boolean
  -- },
  -- These keys only fire in NORMAL mode, i.e. after Esc Esc inside fs. While fs
  -- runs you are in terminal mode and every key belongs to fs, so the always-on
  -- escape hatch (<C-t>, kill and close) ships as a module default in
  -- lua/lib/fist.lua and is not offered here.
  -- "hide" keeps fs running hidden; "close" removes the window for good.
  keys = { -- keymaps active inside the float
    q = "hide", -- hide (close) the floating terminal
  },
}

local function root_dir()
  local lv = rawget(_G, "LazyVim")
  if lv and type(lv.root) == "function" then
    return lv.root()
  end
  return vim.fn.getcwd()
end

return {
  {
    "folke/snacks.nvim",
    optional = true,
    init = function()
      require("lib.fist").setup_explorer({ win = win })
    end,
    keys = {
      {
        "-",
        function()
          require("lib.fist").open({ win = win })
        end,
        desc = "Explorer (f:st, current dir)",
      },
      {
        "<leader>e",
        function()
          require("lib.fist").open({ dir = root_dir(), win = win })
        end,
        desc = "Explorer (f:st, root dir)",
      },
      {
        "<leader>E",
        function()
          require("lib.fist").open({ dir = vim.fn.getcwd(), win = win })
        end,
        desc = "Explorer (f:st, cwd)",
      },
      {
        "<leader>fe",
        function()
          require("lib.fist").open({ dir = root_dir(), win = win })
        end,
        desc = "Explorer (f:st, root dir)",
      },
      {
        "<leader>fE",
        function()
          require("lib.fist").open({ dir = vim.fn.getcwd(), win = win })
        end,
        desc = "Explorer (f:st, cwd)",
      },
      {
        "<leader>fo",
        function()
          require("lib.fist").open({ win = win })
        end,
        desc = "f:st (browse here)",
      },
      {
        "<leader>fO",
        function()
          require("lib.fist").open({ args = { ":rg" }, win = win })
        end,
        desc = "f:st (search contents)",
      },
    },
  },
}
