# nvimdebug

A VS Code-inspired Run & Debug experience for Neovim built on top of `nvim-dap`.

## Features

- **Unified Run & Debug Sidebar**: single-buffer collapsible accordion with `VARIABLES`, `WATCH`, `CALL STACK`, and `BREAKPOINTS` (including exception filters).
- **Bottom Drawer**: switchable `Debug Console` (REPL with expandable object trees) and `Output` (with jumpable `file:line` links).
- **Floating Toolbar**: compact clickable controls (`Continue/Pause`, `Over`, `Into`, `Out`, `Restart`, `Stop`) with live session status pill.
- **Interactive Hover & Inline Values**: expandable floating inspector (`<leader>dh`) and EOL virtual text highlighting changed variables.
- **Full `.vscode/launch.json` Support**: JSONC parser, `${...}` variable expansion, `envFile`, `preLaunchTask`/`postDebugTask` via `.vscode/tasks.json`, and `compounds` (`stopAll`).
- **Zero-Config Detection**: automatically detects Node, Bun, Vite, Next.js, Astro (`pwa-node` / `pwa-chrome`), and Rust (`codelldb`).
- **Atomic Persistence**: saves breakpoints (enabled/disabled/conditional/logpoints), watches, and exception filters per workspace in `stdpath("data")/nvimdebug/`.

## Running Tests

```bash
bash tests/run.sh
```
