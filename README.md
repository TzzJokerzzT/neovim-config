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

- `projects` — `:Projects` opens a selector over the projects this config knows
  about, and entering one changes the cwd with a configurable scope
  (`global`/`tab`/`window`), restores its session and runs hooks.
  Roots are detected upward from `.git`, `package.json`, `Cargo.toml`, `go.mod`
  and other configurable markers; the registry is one JSON file under
  `stdpath("data")` written atomically. Discovery never runs at startup: the
  plugin is lazy, with commands and keys. It also ships monorepo workspaces,
  per-project tasks in a terminal, git branch/status in the rows, ssh remotes,
  notes/TODOs, harpoon-style pinned files, a statusline component and
  `:checkhealth projects`. `.project.json` is read as data; `.nvim.lua` only
  runs after an explicit trust decision tied to the file hash. `:h projects`
  documents the commands, the design options of the built-in window, the Lua
  API and the events.
