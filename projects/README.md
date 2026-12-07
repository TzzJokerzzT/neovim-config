# projects.nvim (local)

A project manager for Neovim with no mandatory dependency.

- **Detection** walks up from a file or the cwd until it meets a configurable
  marker: `.git`, `package.json`, `Cargo.toml`, `go.mod`, `Makefile`,
  `*.csproj`, and more.
- **Registry** is one JSON file under `stdpath("data")`, written atomically
  (temporary file + rename), holding name, first/last access, open counter,
  pins, tags, notes, TODOs, pinned files and trust hashes.
- **`:Projects`** opens a selector. The default backend is `vim.ui.select`, so
  it works with zero plugins. Telescope, fzf-lua and snacks.nvim are picked up
  when installed, and a fully configurable built-in window is always available.
- **Entering** changes the cwd with a configurable scope (`:cd`, `:tcd`,
  `:lcd`), restores the saved session, reads the local project config and runs
  hooks.
- **Sessions** are `:mksession` files, one per project, saved on leave and on
  exit, replayed on entry.
- **Local config** (`.project.json`, `.nvim.lua`): data is read freely; code
  runs only after an explicit trust decision tied to the file hash.
- **Tasks**, **git decoration** (cached, so rows never block on a process),
  **monorepo workspaces**, **ssh remotes** (commands run through ssh, never a
  local shell),
  **notes/TODOs**, **pinned files**, a **statusline component** and
  **`:checkhealth projects`**.

Nothing is scanned, detected or required at startup: the lazy spec uses `cmd`
and `keys`, so the first command or key does all the work.

## Install in this config

`lua/plugins/projects.lua` registers this directory with lazy.nvim:

```lua
{
  dir = vim.fn.stdpath("config") .. "/projects",
  lazy = true,
  cmd = { "Projects", "ProjectAdd", "ProjectRemove", "ProjectScan", ... },
  config = function()
    require("projects").setup({})
  end,
}
```

To publish it as a standalone plugin, this directory is already a plugin root:
`lua/projects/`, `plugin/projects.lua`, `doc/projects.txt`, `tests/`.

## Quick start

```vim
:ProjectAdd ~/dev/my-app
:ProjectScan ~/dev
:Projects
```

```lua
require("projects").setup({
  scope = "tab",           -- global | tab | window
  picker = "auto",         -- ui | window | telescope | fzf-lua | snacks | auto
  design = { layout = "float", width = 0.62, height = 0.55, border = "rounded" },
  hooks = {
    on_enter = function(entry) vim.env.PROJECT = entry.name end,
  },
  statusline = { format = "{icon} {name}" },
})
```

`{ function() return require("projects").statusline() end }` is the lualine
component.

## Docs

`:h projects` — or read `doc/projects.txt`. It covers every command, every
option, the trust model, the remote/ssh quoting, the Lua API and the events
(`User ProjectsEnter`, `User ProjectsLeave`).

## Specs

```sh
./tests/run.sh
```

Six headless spec files (366 assertions here, 361 from a standalone checkout)
assert through the public interface:
config validation, root detection and workspaces, the atomic store, sessions,
scopes/hooks/autocmd, the selector and its design, every picker adapter with
stubs, local config trust, tasks, git (mocked and real), ssh, statusline,
health, the public API, the commands, plus a regression spec for the review
findings (ssh argv order, non-blocking rows, fzf preview, API surface).
