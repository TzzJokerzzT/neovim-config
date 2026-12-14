# External dependencies

What this Neovim configuration needs from the machine, beyond the plugins that
lazy.nvim installs into `~/.local/share/nvim/lazy`.

lazy.nvim only installs Neovim plugins. Everything below is an ordinary system
program that lives outside this repository and has to exist on a new machine
before the configuration behaves the same way.

## Required

`f:st` (`<leader>fo`) is the external `fs` binary, a Rust TUI. This repository
only ships the bridge that runs it in a floating terminal; the binary itself is
not in the repo and is not installed by the config. On this machine it is
`~/.cargo/bin/fs`.

| Tool | Why                                                                                      |
| ---- | ---------------------------------------------------------------------------------------- |
| `fs` | f:st itself. Without it `<leader>fo` notifies and opens nothing.                          |
| `fd` | `fs` shells out to `fd` for its Find pane (`:fd`, the default view).                      |
| `rg` | `fs` shells out to `rg` for its Search pane (`:rg`), the full text search.                |

Install `fs` with any one of:

```sh
curl -fsSL https://raw.githubusercontent.com/Squirreljetpack/fist/main/install.sh | sh
cargo install fist
brew install Squirreljetpack/tap/fist
yay -S fist-bin
npm install -g @squirreljetpack/fist
```

Install the helpers with the package manager:

```sh
sudo pacman -S fd ripgrep     # Arch
sudo apt install fd-find ripgrep   # Debian/Ubuntu: the binary is `fdfind`, symlink it
brew install fd ripgrep       # macOS
```

> Debian and Ubuntu rename `fd` to `fdfind`. `fs` looks for `fd`, so add a
> symlink: `ln -s $(command -v fdfind) ~/.local/bin/fd`.

## Optional

These improve what you see but never block anything. A missing entry here is
not a broken configuration, and the startup check ignores them.

| Tool                 | Unlocks                                                                          |
| -------------------- | -------------------------------------------------------------------------------- |
| `bat`                | Syntax-highlighted file previews inside f:st.                                     |
| `eza`                | Directory listings with icons in f:st previews.                                   |
| `mm` (matchmaker)    | Fuzzy matching in the f:st prompt.                                                |
| `kreuzberg`          | Text extraction, so documents preview as text instead of binary noise.             |
| `mediainfo`          | Media metadata for audio and video previews.                                       |
| `zoxide`             | The `z` shell jump. Shell-level, not used by Neovim, but part of this setup.        |
| `wl-copy`/`wl-paste` | Remote clipboard on Wayland, used by `lua/config/remote_clipboard.lua`.            |
| `mpv`                | The pomodoro break sound (`lua/lib/pomodoro.lua`).                                 |
| `playerctl`          | Spotify controls over MPRIS (`lua/plugins/spotify.lua`).                           |

## Neovim floor

Neovim **0.10 or newer**. The f:st bridge uses `vim.fs.joinpath`,
`stdpath("run")` and `vim.uv`, so anything older fails at require time. The
machine this document was written on runs Neovim 0.12.6 with LuaJIT 2.1.

## Machine-specific traps

- `lua/plugins/theme.lua` is a **symlink** into
  `~/.local/state/omarchy/current/theme/neovim.lua`. On a machine without
  Omarchy, or before that theme has been generated, the link dangles and the
  colorscheme plugin silently does nothing. Replace it with a regular file or
  delete it and set the colorscheme yourself.
- **mason installs LSP servers, formatters and linters per machine**, under
  `~/.local/share/nvim/mason`, not per repository. A fresh clone has the mason
  configuration but none of the binaries: run `:Mason` once and let it install
  the servers the configuration enables.
- `lazy-lock.json` pins plugin revisions, so plugin drift is not a risk; the
  programs on this page are the part that is not pinned.

## Verify after installing

```sh
fs --version        # expect "fist <version>"
fs :tool check      # inside fs: reports which optional helpers it can find
```

Then, in Neovim:

1. `<leader>fo` opens f:st in a float.
2. `Enter` on a file opens it in the current Neovim instance, no second window.
3. A missing `fs` shows the warning described below instead of doing nothing.

The specs must pass from the config root:

```sh
cd ~/.config/nvim
nvim --clean -l tests/fist_spec.lua        # all 37 checks passed
nvim --clean -l tests/toolcheck_spec.lua   # all 14 checks passed
```

## What happens without `fs`

Nothing else breaks. `M.open()` in `lua/lib/fist.lua` checks
`vim.fn.executable("fs")` first and, when it is missing, notifies
``f:st: `fs` is not in PATH`` and returns `nil` (lines 163-166). The keymap,
snacks.nvim and the rest of the configuration are untouched.

Since that notification only appears when you press the key, the configuration
also runs a check once at startup: when `fs`, `fd` or `rg` is missing, it warns
once per session, naming the missing tools and pointing back at this document.
The check lives in `lua/config/toolcheck.lua` and is wired in
`lua/config/autocmds.lua`.
