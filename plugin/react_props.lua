-- react_props: register :ReactProps and its toggle keymap.
--
--   <leader>rp   open or close the floating panel with the props of the JSX
--                component under the cursor
--
--   :ReactProps  same thing, for people who prefer commands
--
-- Everything stays in the current buffer: no import following, no LSP.

if vim.g.loaded_react_props then
  return
end
vim.g.loaded_react_props = true

vim.api.nvim_create_user_command("ReactProps", function()
  require("lib.react_props").toggle()
end, { desc = "Toggle the React props panel for the component under the cursor" })

vim.keymap.set("n", "<leader>rp", "<cmd>ReactProps<cr>", { desc = "React props panel (toggle)" })

vim.api.nvim_create_user_command("ReactPropsGoto", function()
  require("lib.react_props").goto_definition()
end, { desc = "Jump to the definition of the component under the cursor" })

-- capital P: the panel shows, this one goes
vim.keymap.set("n", "<leader>rP", "<cmd>ReactPropsGoto<cr>", { desc = "React props: go to the definition" })
