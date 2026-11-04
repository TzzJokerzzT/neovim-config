# 💤 LazyVim

A starter template for [LazyVim](https://github.com/LazyVim/LazyVim).
Refer to the [documentation](https://lazyvim.github.io/installation) to get started.

## Local plugins

- `json_to_ts` — `:JsonToTs` turns JSON or an object literal into TypeScript
  types (`{back_shiny: null}` + `{back_shiny: "x.png"}` becomes
  `back_shiny: string | null`). Select some JSON and press `<leader>jt`, or see
  `:h json_to_ts` for the commands, the inference rules and the Lua API.
