return {
  {
    "zongben/dbout.nvim",
    build = "npm install",
    lazy = true,
    cmd = { "Dbout" },
    config = function()
      require("dbout").setup({})
    end,
  },
}
