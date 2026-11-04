-- json_to_ts: register :JsonToTs and its keymaps.
--
--   <leader>jt  normal  convert the whole buffer into a typescript split
--   <leader>jt  visual  replace the selection with generated types
--
--   :JsonToTs [Name]   whole buffer (or clipboard) -> split
--   :JsonToTs! [Name]  whole buffer -> replace in place
--   :'<,'>JsonToTs     range -> replace in place

if vim.g.loaded_json_to_ts then
  return
end
vim.g.loaded_json_to_ts = true

vim.api.nvim_create_user_command("JsonToTs", function(args)
  local ok, err = require("lib.json_to_ts").run(args)
  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
  end
end, {
  range = true,
  bang = true,
  nargs = "?",
  desc = "Generate TypeScript types from JSON or an object literal",
})

vim.keymap.set("n", "<leader>jt", "<cmd>JsonToTs<cr>", { desc = "JSON to TypeScript types" })
vim.keymap.set("x", "<leader>jt", "<cmd>JsonToTs<cr>", { desc = "JSON to TypeScript types" })
