# Neovim Configuration (LazyVim + Omarchy)

**English** | [Español](README.es.md) | [External Dependencies Reference](doc/external-dependencies.md)

A [LazyVim](https://github.com/LazyVim/LazyVim)-based Neovim configuration (Neovim `>= 0.10`, tested on `0.12.6`) tuned for TypeScript/JavaScript, React, Astro, Tailwind CSS, and Rust. It pairs floating `oil.nvim` + `f:st` navigation, per-project Biome/ESLint/Prettier auto-detection, JS/TS and Rust DAP debugging, local helper plugins (`projects`, `json_to_ts`, `react_props`, `pomodoro`), and live **Omarchy** desktop theme synchronization.

> [!IMPORTANT]
> **Optimized for Omarchy.** This configuration integrates directly with [Omarchy](https://omarchy.org/) (symlinked active theme, live `LazyReload` hot-reloading, terminal transparency, and a Wayland/`tmux`/SSH clipboard bridge). **If you use this configuration outside Omarchy, you must modify the Omarchy-coupled files** listed in [Using Outside Omarchy](#using-outside-omarchy) so theme loading, opacity, and clipboard behavior work properly on your machine.

---

## Quick Start

1. **Install prerequisites:** Neovim `>= 0.10`, `git`, a Nerd Font, Node.js, a C compiler (`gcc` or `clang`), plus `fs`, `fd`, and `rg` (see [External Dependencies & Setup](#external-dependencies--setup)).
2. **Back up and clone** into `~/.config/nvim`:

   ```sh
   mv ~/.config/nvim ~/.config/nvim.bak
   git clone https://github.com/TzzJokerzzT/neovim-config.git ~/.config/nvim
   ```

3. **Adapt for non-Omarchy systems (if applicable):** Review [Using Outside Omarchy](#using-outside-omarchy) before starting Neovim.
4. **Launch Neovim:** `lazy.nvim` bootstraps automatically and installs the **78 active plugins** pinned in `lazy-lock.json`.
5. **Install machine-local servers/adapters:** Run `:Mason` inside Neovim to install LSP servers, formatters, linters, and DAP adapters under `~/.local/share/nvim/mason`.
6. **Verify:** Run `fs --version` in your shell and `:checkhealth` + `:checkhealth projects` inside Neovim.

---

## Omarchy Optimization & Using Outside Omarchy

### Why It Is Optimal on Omarchy

- **Live desktop theme hot-reload:** Omarchy updates `~/.local/state/omarchy/current/theme/neovim.lua`, which `lua/plugins/theme.lua` symlinks, and triggers `User LazyReload` so `lua/plugins/omarchy-theme-hotreload.lua` switches Neovim's colorscheme and reapplies transparency without restarting.
- **Pre-cached theme pool:** `lua/plugins/all-themes.lua` declares 20 colorscheme plugins lazily so Omarchy's theme switcher can activate any of them without cloning during a switch.
- **Terminal transparency:** `plugin/after/transparency.lua` and `lua/plugins/lualine-transparent.lua` clear background highlight groups to blend with transparent Omarchy terminals.
- **Remote & Wayland clipboard:** `lua/config/remote_clipboard.lua` (loaded in `lua/config/options.lua`) handles Wayland (`wl-copy`/`wl-paste`), `tmux`, `herdr`, SSH, and OSC 52 without blocking paste operations on unanswered OSC 52 queries.

### Using Outside Omarchy

If you run macOS, X11, or any Linux distribution without Omarchy, apply the changes in this table:

| File                                                                    | Behavior on Omarchy                                                                                                     | Required Change Outside Omarchy                                                                                                                                                                                            |
| ----------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lua/plugins/theme.lua`                                                 | Symlink pointing to `~/.local/state/omarchy/current/theme/neovim.lua` (`omacom/aether.nvim` + LazyVim colorscheme).     | Delete the symlink (it dangles outside Omarchy) or replace it with a regular Lua file returning `{ { "LazyVim/LazyVim", opts = { colorscheme = "<your-theme>" } } }`.                                                      |
| `lua/plugins/omarchy-theme-hotreload.lua`                               | Hooks `User LazyReload` to unload `plugins.theme`, reapply the colorscheme, and source `plugin/after/transparency.lua`. | Delete the file or add `enabled = false` to its plugin spec.                                                                                                                                                               |
| `lua/plugins/all-themes.lua`                                            | Pre-declares 20 lazy theme specs for instant Omarchy theme switching.                                                   | Optional: remove themes you do not use to trim plugin storage and `lazy-lock.json`.                                                                                                                                        |
| `plugin/after/transparency.lua` & `lua/plugins/lualine-transparent.lua` | Clears backgrounds on `Normal`, `NormalFloat`, `StatusLine`, `CursorLine`, and Lualine middle sections `b`/`c`.         | Delete or disable both files if you use an opaque terminal or want solid colorscheme backgrounds.                                                                                                                          |
| `lua/config/remote_clipboard.lua` (via `lua/config/options.lua`)        | Inspects Linux `/proc/` ancestor processes and configures `wl-copy`/`wl-paste`, `tmux`, and OSC 52 clipboard handlers.  | Remove `require('config.remote_clipboard').setup()` from `lua/config/options.lua` on macOS/X11/non-Omarchy setups (or set `vim.g.omarchy_remote_clipboard_sync = false` / `vim.g.omarchy_remote_clipboard_osc52 = false`). |

---

## Configuration Architecture

### Core Options & Extras

- **Options (`lua/config/options.lua`):** `relativenumber = false`, `vim.g.autoformat = true`, `vim.g.lazyvim_prettier_needs_config = true` (prevents Prettier from formatting Biome projects), and `remote_clipboard.setup()`.
- **LazyVim extras in `lua/config/lazy.lua`:** `lang.typescript`, `formatting.prettier`, `linting.eslint`, `dap.core`, `lang.json`, `lang.markdown`.
- **LazyVim extras in `lazyvim.json`:** `ai.copilot-native`, `coding.mini-surround`, `lang.astro`, `lang.rust`, `lang.tailwind`, `lang.toml`.
- **Disabled defaults:** `LazyVim` news alerts (`lua/plugins/disable-news-alert.lua`), `snacks.explorer`, `snacks.scroll`, `bufferline.nvim`, `sidekick.nvim`, `summon.nvim`, and `angularls` LSP.

### Per-Project JS/TS Tooling Auto-Detection

`lua/plugins/project-tools.lua`, `lua/plugins/lsp-local-binaries.lua`, and `lua/config/autocmds.lua` automatically isolate Biome, ESLint, and Prettier per project (including monorepos):

- **Biome projects (`biome.json` / `biome.jsonc`):** `biome` LSP attaches upward to the config directory, stops any `eslint` client on the buffer, and Conform runs `biome-check` exclusively.
- **ESLint / Prettier projects:** Conform skips `biome-check` and runs `prettier` when Biome is absent; `eslint` targets JS/TS/JSX/TSX/Vue/Astro.
- **Startup & directory notifications:** `autocmds.lua` notifies once per `package.json` directory which tooling stack is active.

### Navigation, Debugging, Autocmds & Tests

- **Single explorer + TUI finder:** `oil.nvim` owns directory navigation in floating windows (`-`, `<leader>e`, `<leader>E`, `<leader>fe`, `<leader>fE`), `f:st` (`fs`) handles fast file/content TUI search in a Snacks float (`<leader>fo`, `<leader>fO`, `<C-t>` to kill), and `snacks.picker` handles fuzzy/TODO pickers (`<leader>ff`, `<leader>st`, `<leader>sT`).
- **Debugging (`nvim-dap`):** LazyVim's `dap.core` + `lang.typescript` + `lang.rust` (`rustaceanvim` + `codelldb`), extended by `lua/lib/dapjs.lua` and `lua/plugins/dap.lua` to wire Mason's `js-debug-adapter` (`pwa-node`) without dropping LazyVim's default JS/TS configs (`<leader>dS` opens `dap.session()`).
- **Autocmds (`lua/config/autocmds.lua`):** Project tool detection, once-per-session `fs`/`fd`/`rg` dependency check (`lua/config/toolcheck.lua`), and macro recording start/stop notifications.
- **Automated test suites:** Run headless with `nvim --clean`:

  ```sh
  for spec in tests/*_spec.lua; do nvim --clean -l "$spec"; done   # 6 specs: c_viper, dapjs, fist, json_to_ts, react_props, toolcheck (351 checks)
  bash projects/tests/run.sh                                        # projects plugin test suite
  ```

### Custom Keymaps Summary

| Keymap                                       | Mode     | Action                                                                   | Source                           |
| -------------------------------------------- | -------- | ------------------------------------------------------------------------ | -------------------------------- |
| `-`, `<leader>e/E/fe/fE`                     | `n`      | Open floating `oil.nvim` explorer                                        | `lua/plugins/oil.lua`            |
| `<leader>fo` / `<leader>fO`                  | `n`      | Open `f:st` file finder / `rg` content search (`<C-t>` kills process)    | `lua/plugins/fist.lua`           |
| `<leader>fs`                                 | `n`, `x` | Open `rip-substitute` buffer search & replace                            | `lua/plugins/ripsubsitute.lua`   |
| `<leader>cp` / `<C-s>`                       | `n`      | Copy relative file path / save with notification                         | `lua/config/keymaps.lua`         |
| `<leader>bq`                                 | `n`      | Delete all buffers except current                                        | `lua/config/keymaps.lua`         |
| `<C-b>` / `<C-d>` / `<C-v>`                  | `i`      | Delete word forward / delete line / paste clipboard                      | `lua/config/keymaps.lua`         |
| `<A-j>` / `<A-k>`                            | `i`      | Move current line down / up                                              | `lua/config/keymaps.lua`         |
| `<leader>k`                                  | `n`      | Enhanced LSP hover (expands TS interfaces/type aliases)                  | `lua/config/keymaps.lua`         |
| `<leader>ts`                                 | `n`      | Sort Tailwind CSS classes (`:TailwindSort`)                              | `lua/config/keymaps.lua`         |
| `<leader>mp`                                 | `n`      | Browser Markdown preview (`:MarkdownPreview`)                            | `lua/config/keymaps.lua`         |
| `<leader>mw` / `mt` / `md`                   | `n`      | `md-render.nvim` preview / tab preview / demo                            | `lua/plugins/markdownrender.lua` |
| `<leader>mn` / `<leader>ms`                  | `n`      | Open Sticky Note / Browse Sticky Notes                                   | `lua/plugins/stickynotes.lua`    |
| `<leader>ms` / `<leader>mh`                  | `n`      | Legacy `:Shades` / `:Huefy` bindings (`nvzone/minty` not installed)      | `lua/config/keymaps.lua`         |
| `gzd` / `gpD` / `gpi` / `gpy` / `gpr` / `gP` | `n`      | `goto-preview` definition / declaration / impl / type / refs / close all | `lua/plugins/gotopreview.lua`    |
| `<leader>dS`                                 | `n`      | `dap.session()`                                                          | `lua/plugins/dap.lua`            |
| `<leader>jt`                                 | `n`, `x` | Convert JSON / object literal to TypeScript types (`:JsonToTs`)          | `plugin/json_to_ts.lua`          |
| `<leader>rp` / `<leader>rP`                  | `n`      | Toggle React props inspector / jump to component definition              | `plugin/react_props.lua`         |
| `<leader>Pp/Pa/Ps/Pt/Pf/Pn/Pw`               | `n`      | `projects` selector, add, scan, task, files, notes, workspaces           | `lua/plugins/projects.lua`       |

---

## Complete Plugin Catalog

The configuration loads **78 active plugins** in `lazy.nvim` (**56 functional plugins** listed below + **22 theme plugins** in [Themes](#themes)), alongside local utility modules and disabled specs.

### Core & Infrastructure (12)

| Plugin              | Repository                    | Description                                                                                                     |
| ------------------- | ----------------------------- | --------------------------------------------------------------------------------------------------------------- |
| `lazy.nvim`         | `folke/lazy.nvim`             | Plugin manager handling lazy-loading and pinned revisions in `lazy-lock.json`.                                  |
| `LazyVim`           | `LazyVim/LazyVim`             | Base Neovim distribution supplying core defaults, extras, and keymaps.                                          |
| `snacks.nvim`       | `folke/snacks.nvim`           | Picker, notifier, floating terminal (`f:st`), image preview, and Zelda dashboard (`lua/plugins/dashboard.lua`). |
| `plenary.nvim`      | `nvim-lua/plenary.nvim`       | Shared Lua utility library required by several plugins.                                                         |
| `nui.nvim`          | `MunifTanjim/nui.nvim`        | UI component primitives used by Noice and floating windows.                                                     |
| `nvim-nio`          | `nvim-neotest/nvim-nio`       | Async I/O library required by `nvim-dap-ui`.                                                                    |
| `which-key.nvim`    | `folke/which-key.nvim`        | Interactive popup displaying available keybindings as you type.                                                 |
| `persistence.nvim`  | `folke/persistence.nvim`      | Automatic session saving and restoration per working directory.                                                 |
| `lazydev.nvim`      | `folke/lazydev.nvim`          | Configures LuaLS with Neovim and LazyVim type definitions.                                                      |
| `mini.icons`        | `nvim-mini/mini.icons`        | Default icon provider across LazyVim UI components.                                                             |
| `nvim-web-devicons` | `nvim-tree/nvim-web-devicons` | Nerd Font filetype icons used by Oil, Incline, and `md-render.nvim`.                                            |
| `volt`              | `nvzone/volt`                 | Lightweight UI framework dependency required by `triforce.nvim`.                                                |

### Navigation, Search & Project Management (7)

| Plugin                | Repository / Path                        | Description                                                                                                                                                                           |
| --------------------- | ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `oil.nvim`            | `stevearc/oil.nvim`                      | Primary floating file explorer for editing the filesystem as a buffer (`lua/plugins/oil.lua`).                                                                                        |
| `flash.nvim`          | `folke/flash.nvim`                       | Fast jump motions and labeled search targets.                                                                                                                                         |
| `grug-far.nvim`       | `MagicDuck/grug-far.nvim`                | Multi-file project search and replace panel.                                                                                                                                          |
| `nvim-rip-substitute` | `chrisgrieser/nvim-rip-substitute`       | Interactive regex search-and-replace popup for the active buffer (`lua/plugins/ripsubsitute.lua`).                                                                                    |
| `todo-comments.nvim`  | `folke/todo-comments.nvim`               | Highlights and searches `TODO`/`FIXME`/`NOTE` tags (`<leader>st` / `<leader>sT` via Snacks).                                                                                          |
| `trouble.nvim`        | `folke/trouble.nvim`                     | Unified list viewer for diagnostics, references, quickfix, and symbols.                                                                                                               |
| `projects`            | `projects/` (`lua/plugins/projects.lua`) | Local lazy-loaded project manager: root detection, atomic JSON registry, sessions, monorepo workspaces, tasks, git status, SSH remotes, notes/TODOs, pinned files, and `:h projects`. |

### LSP, Completion, Formatting & Linting (12)

| Plugin                 | Repository                            | Description                                                                                                                  |
| ---------------------- | ------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| `nvim-lspconfig`       | `neovim/nvim-lspconfig`               | LSP client setups customized for Biome monorepo `root_dir`, ESLint filetypes, and disabled `angularls`.                      |
| `mason.nvim`           | `mason-org/mason.nvim`                | Installs and manages external LSP, DAP, linter, and formatter binaries.                                                      |
| `mason-lspconfig.nvim` | `mason-org/mason-lspconfig.nvim`      | Connects Mason-installed servers with `nvim-lspconfig`.                                                                      |
| `blink.cmp`            | `saghen/blink.cmp`                    | Fast completion engine for LSP, snippets, paths, and buffers.                                                                |
| `friendly-snippets`    | `rafamadriz/friendly-snippets`        | Multi-language snippet pack consumed by `blink.cmp`.                                                                         |
| `conform.nvim`         | `stevearc/conform.nvim`               | Async formatter configured for mutually exclusive `biome-check` vs `prettier` (`lua/plugins/project-tools.lua`).             |
| `nvim-lint`            | `mfussenegger/nvim-lint`              | Asynchronous linter runner integrated with LazyVim.                                                                          |
| `SchemaStore.nvim`     | `b0o/SchemaStore.nvim`                | JSON and YAML schema catalog for `jsonls`.                                                                                   |
| `goto-preview`         | `rmagatti/goto-preview`               | Floating previews for LSP definitions, declarations, implementations, types, and references (`lua/plugins/gotopreview.lua`). |
| `tailwind-tools`       | `luckasRanarison/tailwind-tools.nvim` | Tailwind CSS class sorting (`:TailwindSort`), concealing, and color tools (`lua/plugins/tailwind-sorter.lua`).               |
| `rustaceanvim`         | `mrcjkb/rustaceanvim`                 | Full-featured Rust `rust-analyzer`, Cargo actions, and `codelldb` DAP integration.                                           |
| `crates.nvim`          | `Saecki/crates.nvim`                  | `Cargo.toml` dependency version diagnostics, completion, and management.                                                     |

### Syntax, Treesitter & Editing (8)

| Plugin                        | Repository                                    | Description                                                                                          |
| ----------------------------- | --------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `nvim-treesitter`             | `nvim-treesitter/nvim-treesitter`             | Syntax tree parsing, highlighting, and indentation.                                                  |
| `nvim-treesitter-textobjects` | `nvim-treesitter/nvim-treesitter-textobjects` | Structural text objects and motions based on Treesitter nodes.                                       |
| `nvim-ts-autotag`             | `windwp/nvim-ts-autotag`                      | Auto-closes and auto-renames HTML, JSX, TSX, and Astro tags.                                         |
| `ts-comments.nvim`            | `folke/ts-comments.nvim`                      | Context-aware comment strings for mixed-syntax files (JSX, Astro, Vue).                              |
| `mini.ai`                     | `nvim-mini/mini.ai`                           | Extended `a`/`i` text objects (arguments, function calls, quotes, blocks).                           |
| `mini.pairs`                  | `nvim-mini/mini.pairs`                        | Automatic pairing of brackets, parentheses, and quotes.                                              |
| `mini.surround`               | `nvim-mini/mini.surround`                     | Add, delete, and replace surrounding delimiters.                                                     |
| `nvim-colorizer.lua`          | `catgoose/nvim-colorizer.lua`                 | Inline color highlights for hex, CSS, `oklch()`, and Tailwind classes (`lua/plugins/colorizer.lua`). |

### Debugging / DAP (4)

| Plugin                  | Repository                        | Description                                                                                  |
| ----------------------- | --------------------------------- | -------------------------------------------------------------------------------------------- |
| `nvim-dap`              | `mfussenegger/nvim-dap`           | DAP client extended by `lua/lib/dapjs.lua` and `lua/plugins/dap.lua` for JS/TS (`pwa-node`). |
| `nvim-dap-ui`           | `rcarriga/nvim-dap-ui`            | Interactive debugger UI panels (scopes, call stack, watches, REPL).                          |
| `nvim-dap-virtual-text` | `theHamsta/nvim-dap-virtual-text` | Inline virtual text showing variable values while stepping.                                  |
| `mason-nvim-dap.nvim`   | `jay-babu/mason-nvim-dap.nvim`    | Bridges Mason DAP adapters (`js-debug-adapter`, `codelldb`) with `nvim-dap`.                 |

### Markdown & Notes (5)

| Plugin                   | Repository                                  | Description                                                                                     |
| ------------------------ | ------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `render-markdown.nvim`   | `MeanderingProgrammer/render-markdown.nvim` | In-buffer rendering for Markdown headings, tables, callouts, and code blocks (`lang.markdown`). |
| `markdown-preview.nvim`  | `iamcco/markdown-preview.nvim`              | Live browser-based Markdown preview (`<leader>mp`, `lang.markdown`).                            |
| `md-render.nvim`         | `delphinus/md-render.nvim`                  | In-Neovim Markdown preview in floating window or tab (`lua/plugins/markdownrender.lua`).        |
| `budoux.lua`             | `delphinus/budoux.lua`                      | Optional CJK phrase-level line breaking dependency for `md-render.nvim`.                        |
| `Sticky-Notes-for-Nvim-` | `Sou1lah/Sticky-Notes-for-Nvim-`            | Floating sticky notes and picker (`lua/plugins/stickynotes.lua`).                               |

### UI, Git, Statusline & Productivity (8)

| Plugin              | Repository / Path                         | Description                                                                                                                                                      |
| ------------------- | ----------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lualine.nvim`      | `nvim-lualine/lualine.nvim`               | Statusline showing mode, Triforce stats, Pomodoro timer, async WakaTime, and transparent middle sections (`lua/plugins/lualine.lua`, `lualine-transparent.lua`). |
| `noice.nvim`        | `folke/noice.nvim`                        | Enhanced cmdline, bottom search, command palette, and LSP doc borders (`lua/plugins/noice.lua`).                                                                 |
| `incline.nvim`      | `b0o/incline.nvim`                        | Floating top-right filename and `[+]` modified badge per window (`lua/plugins/incline.lua`).                                                                     |
| `gitsigns.nvim`     | `lewis6991/gitsigns.nvim`                 | Git diff indicators, inline blame, and hunk staging in the sign column.                                                                                          |
| `smear-cursor.nvim` | `sphamba/smear-cursor.nvim`               | Smooth trailing cursor animation with particles (`lua/plugins/smear-cursor.lua`).                                                                                |
| `triforce.nvim`     | `DrKJeff16/triforce.nvim`                 | Zelda-themed XP, levels, streaks, and achievements displayed in Lualine (`lua/plugins/triforce.lua`).                                                            |
| `vim-wakatime`      | `wakatime/vim-wakatime`                   | Automatic coding-time telemetry synced with WakaTime (`lua/plugins/wakatime.lua`).                                                                               |
| `theme-hotreload`   | `lua/plugins/omarchy-theme-hotreload.lua` | Reloads Omarchy's active colorscheme and transparency on `User LazyReload`.                                                                                      |

### Local Utility Modules & Scripts

- **`f:st` bridge (`lua/lib/fist.lua`, `scripts/fist-open`, `lua/plugins/fist.lua`):** Runs `fs` in a rounded Snacks floating terminal (`<leader>fo`, `<leader>fO`), opens selected files safely in the current Neovim instance via `$FIST_CHOICE_FILE` + `--remote-expr` + `fnameescape()`, and binds `<C-t>` to kill and close.
- **`json_to_ts` (`lua/lib/json_to_ts.lua`, `plugin/json_to_ts.lua`, `:h json_to_ts`):** Lenient JSON/JS object parser that emits TypeScript interfaces with nullable union and array merging (`:JsonToTs`, `<leader>jt`).
- **`react_props` (`lua/lib/react_props.lua`, `plugin/react_props.lua`, `:h react_props`):** Floating React component prop inspector (`<leader>rp`, `<leader>rP`) resolving components across buffer → relative import → LSP definition.
- **`pomodoro` (`lua/lib/pomodoro.lua`, `ringtone/phone.mp3`):** Custom Pomodoro timer displayed in Lualine with break alerts via `mpv`.
- **`enhanced_hover` (`lua/lib/enhanced_hover.lua`):** Expands TypeScript interface/type alias definitions inside LSP hover (`<leader>k`).
- **`dapjs` (`lua/lib/dapjs.lua`):** Idempotently merges Mason `js-debug-adapter` configurations into LazyVim's TypeScript DAP setup.
- **`snacks-image-fix` (`plugin/snacks-image-fix.lua`):** Reversible local patch fixing two upstream `snacks.image` bugs (placement deletion using real IDs and resetting `self.sent = false`).
- **`toolcheck` (`lua/config/toolcheck.lua`):** Once-per-session startup check warning when `fs`, `fd`, or `rg` is missing.
- **`remote_clipboard` (`lua/config/remote_clipboard.lua`):** Wayland, `tmux`, `herdr`, SSH, and OSC 52 clipboard handler.

### Explicitly Disabled Plugins

- `akinsho/bufferline.nvim`, `folke/sidekick.nvim`, `salkhalil/summon.nvim`, `snacks.explorer`, `snacks.scroll`, `angularls` LSP, and LazyVim/Neovim startup news notifications (`lua/plugins/disabled.lua`, `snacks-animated-scrolling-off.lua`, `lsp-local-binaries.lua`, `disable-news-alert.lua`).

---

## Themes

The configuration uses three theme layers: **Omarchy's live theme symlink** (`lua/plugins/theme.lua` + `omarchy-theme-hotreload.lua` + `plugin/after/transparency.lua`), **a pre-installed theme pool** (`lua/plugins/all-themes.lua`), and **custom local colorschemes** (`lua/plugins/colorscheme.lua` + `colors/`).

### Custom Local Colorschemes

| Theme            | Status                                         | Location                                           | Notes                                                                                    |
| ---------------- | ---------------------------------------------- | -------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `cyberpunk_2077` | **Active** (`lazy = false`, `priority = 1000`) | `lua/cyberpunk_2077/`, `colors/cyberpunk_2077.lua` | Custom transparent Cyberpunk theme with dedicated language highlights.                   |
| `c_viper`        | Optional (commented out in `colorscheme.lua`)  | `lua/c_viper/`, `colors/c_viper.lua`               | Custom dark purple/neon theme with Treesitter/LSP highlights (`tests/c_viper_spec.lua`). |
| `baiken`         | Optional (commented out in `colorscheme.lua`)  | `lua/baiken/`, `colors/baiken.lua`                 | Custom local theme (`transparent = false` by default).                                   |

### External Theme Plugins (21 Active Specs)

| Plugin (`lazy.nvim` name) | Repository                   | Description                                                               |
| ------------------------- | ---------------------------- | ------------------------------------------------------------------------- |
| `aether`                  | `omacom/aether.nvim` (`v3`)  | Active Omarchy-managed theme spec generated in `lua/plugins/theme.lua`.   |
| `aether.nvim`             | `bjarneo/aether.nvim`        | Upstream Aether theme entry in `lua/plugins/all-themes.lua`.              |
| `ashen.nvim`              | `ficcdaf/ashen.nvim`         | Warm ember and dark charcoal palette.                                     |
| `bamboo.nvim`             | `ribru17/bamboo.nvim`        | Low-contrast dark green/warm botanical palette.                           |
| `catppuccin`              | `catppuccin/nvim`            | Pastel dark/light theme family (`mocha`, `macchiato`, `frappe`, `latte`). |
| `ethereal.nvim`           | `bjarneo/ethereal.nvim`      | Cool atmospheric dark palette for Omarchy themes.                         |
| `everforest-nvim`         | `neanias/everforest-nvim`    | Comfortable muted green forest palette.                                   |
| `flexoki-neovim`          | `kepano/flexoki-neovim`      | Inky high-legibility warm dark/light palette.                             |
| `gruvbox.nvim`            | `ellisonleao/gruvbox.nvim`   | Classic retro warm earthy colorscheme.                                    |
| `hackerman.nvim`          | `bjarneo/hackerman.nvim`     | High-contrast neon-green dark hacker theme.                               |
| `kanagawa.nvim`           | `rebelot/kanagawa.nvim`      | Japanese woodblock-inspired dark/light theme.                             |
| `lumon.nvim`              | `omacom-io/lumon.nvim`       | Clean minimalist Severance-inspired Omarchy theme.                        |
| `matteblack.nvim`         | `tahayvr/matteblack.nvim`    | Minimalist deep matte-black dark theme.                                   |
| `miasma.nvim`             | `OldJobobo/miasma.nvim`      | Misty muted green/grey forest theme.                                      |
| `monokai-pro.nvim`        | `loctvl842/monokai-pro.nvim` | Monokai Pro dark theme with multiple filters.                             |
| `nightfox.nvim`           | `EdenEast/nightfox.nvim`     | Customizable theme suite (`nightfox`, `duskfox`, `carbonfox`, etc.).      |
| `retro-82.nvim`           | `OldJobobo/retro-82.nvim`    | 80s retro synth-inspired dark theme.                                      |
| `rose-pine`               | `rose-pine/neovim`           | Soho-inspired muted pine/rose dark & dawn palettes.                       |
| `tokyonight.nvim`         | `folke/tokyonight.nvim`      | Clean blue-violet dark/day theme family (LazyVim default fallback).       |
| `vantablack.nvim`         | `bjarneo/vantablack.nvim`    | Ultra-dark true-black high-contrast theme.                                |
| `white.nvim`              | `bjarneo/white.nvim`         | Minimalist bright light theme.                                            |

---

## External Dependencies & Setup

`lazy.nvim` only manages Neovim plugins. The external programs below live outside this repository and must be installed on the system (see also [doc/external-dependencies.md](doc/external-dependencies.md)).

### 1. Core System Requirements

- **Neovim `>= 0.10`** (`vim.uv`, `vim.fs.joinpath`, `vim.system`; tested on `0.12.6`).
- **`git`** (plugin cloning and `gitsigns.nvim` / `projects` git status).
- **Nerd Font** (icons in Lualine, Oil, Snacks dashboard, Incline, and Triforce).
- **C compiler (`gcc` or `clang`) + `tree-sitter` CLI** (compiling Treesitter parsers).
- **Node.js & npm/pnpm** (required for TypeScript/ESLint/Astro/Tailwind LSPs, `prettier`, `js-debug-adapter`, and `markdown-preview.nvim`).

### 2. Required for `f:st` Navigation (`<leader>fo` / `<leader>fO`)

`lua/config/toolcheck.lua` checks for these three binaries once per session at startup and warns if any are missing (without breaking the rest of Neovim):

| Binary           | Role                                                                                                              |
| ---------------- | ----------------------------------------------------------------------------------------------------------------- |
| `fs`             | `f:st` TUI file browser (`<leader>fo` / `<leader>fO`).                                                            |
| `fd`             | Backend used by `fs` for file discovery (`:fd`).                                                                  |
| `rg` (`ripgrep`) | Backend used by `fs` for content search (`:rg`) and by `grug-far.nvim` / `nvim-rip-substitute` / `snacks.picker`. |

**Installation:**

```sh
# 1. Install fs (pick one method)
yay -S fist-bin                                                                      # Arch / Omarchy (AUR)
cargo install fist                                                                   # Cargo
brew install Squirreljetpack/tap/fist                                                # macOS / Homebrew
npm install -g @squirreljetpack/fist                                                 # npm
curl -fsSL https://raw.githubusercontent.com/Squirreljetpack/fist/main/install.sh | sh

# 2. Install fd and ripgrep
sudo pacman -S fd ripgrep           # Arch / Omarchy
sudo apt install fd-find ripgrep    # Debian / Ubuntu (then symlink: ln -s $(command -v fdfind) ~/.local/bin/fd)
brew install fd ripgrep             # macOS
```

**Verification:**

```sh
fs --version        # should print "fist <version>"
fs :tool check      # inside fs: verifies which helpers it detects
```

Then inside Neovim: press `<leader>fo`, select a file with `Enter` (opens in the current Neovim buffer), and test `<C-t>` to kill/close the float.

### 3. Machine-Local Mason Tools

Run `:Mason` after the first launch so Mason installs LSP servers, formatters, linters, and DAP adapters into `~/.local/share/nvim/mason`:

- **LSPs:** `vtsls`, `eslint-lsp`, `biome`, `astro-language-server`, `tailwindcss-language-server`, `json-lsp`, `taplo`, `marksman`, `lua-language-server`.
- **Formatters:** `prettier`, `stylua` (plus `biome` if not project-local).
- **DAP adapters:** `js-debug-adapter` (JS/TS debugging), `codelldb` (Rust debugging).

### 4. Optional Feature-Specific Tools

| Tool                                            | Feature Unlocked                                                                                                      | How to Configure / Verify                                                                                     |
| ----------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `bat`, `eza`, `mm`, `kreuzberg`, `mediainfo`    | Syntax previews, icon directory previews, fuzzy matching, document text extraction, and media metadata inside `f:st`. | Install via your package manager (`pacman -S bat eza mediainfo`) and confirm with `fs :tool check`.           |
| `wakatime-cli`                                  | Coding time widget in Lualine (`lua/plugins/lualine.lua`) + telemetry (`vim-wakatime`).                               | Install `wakatime-cli` in `PATH` and add your API key in `~/.wakatime.cfg`; test with `wakatime-cli --today`. |
| `mpv`                                           | Break alert audio (`ringtone/phone.mp3`) in `lua/lib/pomodoro.lua`.                                                   | Install `mpv` (`pacman -S mpv` / `brew install mpv`).                                                         |
| `wl-clipboard` (`wl-copy`, `wl-paste`) + `tmux` | Remote/Wayland clipboard integration via `lua/config/remote_clipboard.lua`.                                           | Install `wl-clipboard` and `tmux` (`pacman -S wl-clipboard tmux`); verify `command -v wl-copy wl-paste`.      |
| `rustup` / `cargo` / `rust-analyzer`            | Rust LSP, formatting, Cargo actions, and crate checks (`rustaceanvim`, `crates.nvim`).                                | Install via `rustup` (`rustup component add rust-analyzer clippy rustfmt`).                                   |
| GitHub Copilot account                          | Inline AI completions (`ai.copilot-native` extra).                                                                    | Authenticate inside Neovim with `:Copilot auth` (or `:LspInfo` / native Copilot sign-in).                     |

---

## Potential Improvements & Roadmap

Concrete cleanup and architectural improvements identified across the current repository:

1. **Keymap & Lua hygiene (`lua/config/keymaps.lua`, `lua/plugins/dap.lua`):**
   - Remove the orphaned `:Shades` (`<leader>ms`) and `:Huefy` (`<leader>mh`) mappings in `lua/config/keymaps.lua` — `nvzone/minty` is not installed, and `<leader>ms` collides with `StickyNotePicker` in `lua/plugins/stickynotes.lua`.
   - Convert global `PathCopy()` and `SaveFile()` functions in `lua/config/keymaps.lua` into `local` functions passed directly to `vim.keymap.set`.
   - Update the stale comment in `lua/plugins/dap.lua` (which still refers to `<leader>ds` being bound in `keymaps.lua`) and decide whether to restore `<leader>ds` for `dap.session()`.
2. **Plugin & theme cleanup:**
   - Remove the duplicate `bjarneo/aether.nvim` entry from `lua/plugins/all-themes.lua` so only Omarchy's `omacom/aether.nvim` (`lua/plugins/theme.lua`) manages `aether`.
   - Reconcile `lua/plugins/colorscheme.lua` (`cyberpunk_2077` with `lazy = false`) with Omarchy's `lua/plugins/theme.lua` so both do not race on startup.
   - Check `lazy = true` on `folke/snacks.nvim` in `lua/plugins/fist.lua`, which overrides LazyVim's `lazy = false` default for `snacks.nvim`.
   - Decide whether to consolidate overlapping Markdown plugins (`render-markdown.nvim`, `markdown-preview.nvim`, `md-render.nvim`) and note tools (`Sticky-Notes-for-Nvim-` vs `projects` notes/TODOs).
   - Delete stale backup `lua/config/remote_clipboard.lua.bak.JBQq5k`, remove disabled placeholder specs (`lua/plugins/sidekick.lua`, `lua/plugins/summon.lua`) if no longer needed, and run `:Lazy clean` to purge uninstalled plugins.
3. **Portability & automation:**
   - Guard Omarchy integrations (`theme.lua`, `omarchy-theme-hotreload.lua`, `transparency.lua`, `remote_clipboard.lua`) behind an environment check (e.g., checking `~/.local/state/omarchy/current/theme/neovim.lua`) so the same repo works seamlessly on non-Omarchy machines without manual edits.
   - Add an explicit Mason `ensure_installed` list (e.g., via `mason-tool-installer.nvim` or `mason.nvim` `opts.ensure_installed`) for deterministic fresh-machine setup.
   - Add a single root test/lint script (and optional CI workflow) running `tests/*_spec.lua`, `projects/tests/run.sh`, and `stylua --check`.
   - Remove `plugin/snacks-image-fix.lua` once upstream `snacks.nvim` fixes placement deletion IDs and resets `self.sent = false`.
