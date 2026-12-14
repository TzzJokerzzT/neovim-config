# consolevim

Console Ninja-inspired live inline runtime logger for Neovim (Node.js, Bun, and Chromium/Brave via CDP + Source Maps).

## Features

- **Embedded `vim.uv` NDJSON Server**: binds `127.0.0.1` on an ephemeral or configured port and writes an atomic workspace discovery file.
- **Zero-Dependency Node & Bun Preload** (`runtime/preload.cjs`): captures `console.log/info/warn/error/debug/dir/table/trace`, `uncaughtExceptionMonitor`, and `unhandledRejection` with exact caller `file:line:col`, circular-safe deep serialization, and clean `socket.unref()` exit behavior.
- **External CLI Wrapper** (`bin/consolevim`): run `consolevim bun dev` or `consolevim npm run dev` from any terminal split.
- **Browser CDP Bridge** (`runtime/cdp-bridge.mjs`): connects to Chromium/Brave remote debugging, resolves Vite/Next.js/Astro Source Maps via Base64 VLQ, and expands remote objects.
- **Inline Virtual Text, Floating Inspector & Log Viewer**: EOL previews with hit counts (`×N`), delta timing (`+Xms`), stale dimming on edit/restart, interactive tree inspector, and filterable chronological viewer.

## Running Tests

```bash
bash tests/run.sh
```
