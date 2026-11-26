# 💤 LazyVim

A starter template for [LazyVim](https://github.com/LazyVim/LazyVim).
Refer to the [documentation](https://lazyvim.github.io/installation) to get started.

## Local plugins

- `json_to_ts` — `:JsonToTs` turns JSON or an object literal into TypeScript
  types (`{back_shiny: null}` + `{back_shiny: "x.png"}` becomes
  `back_shiny: string | null`). Select some JSON and press `<leader>jt`, or see
  `:h json_to_ts` for the commands, the inference rules and the Lua API.

- `react_props` — `<leader>rp` opens a floating panel with the props of the
  React component under the cursor, parsed from the buffer with
  `vim.treesitter`: the file path with the line, every prop the JSX site
  passes with its value and its type (declared when the signature is in the
  buffer, inferred from the value otherwise), and how that compares to the
  component's declared props. `<leader>rP` jumps to the definition, opening the
  component's file when it lives elsewhere. Resolution goes buffer → relative
  import → LSP definition request, so aliases and barrels work when tsserver is
  attached. See `:h react_props` for the output, the navigation, the resolution
  order and the Lua API.
