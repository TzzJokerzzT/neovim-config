local h = require("tests.helpers")
local launch = require("nvimdebug.launch")
local adapters = require("nvimdebug.adapters")

local tmp = h.tmpdir()

h.section("envFile and variable expansion")
h.write(tmp .. "/.env", {
  "# comment line",
  "PORT=4040",
  'export GREETING="hello world"',
  "INLINE=abc # trailing comment",
})
h.write(tmp .. "/.vscode/launch.json", {
  "{",
  '  // launch config with comments',
  '  "version": "0.2.0",',
  '  "configurations": [',
  "    {",
  '      "type": "node",',
  '      "request": "launch",',
  '      "name": "API Server",',
  '      "program": "${workspaceFolder}/src/index.ts",',
  '      "envFile": "${workspaceFolder}/.env",',
  '      "env": { "PORT": "${env:PORT}", "CUSTOM": "${workspaceFolderBasename}" },',
  "    },",
  "    {",
  '      "type": "chrome",',
  '      "request": "launch",',
  '      "name": "Web Client",',
  '      "url": "http://localhost:${env:PORT}",',
  "    },",
  "  ],",
  '  "compounds": [',
  "    {",
  '      "name": "Full Stack",',
  '      "configurations": ["API Server", "Web Client"],',
  '      "stopAll": true,',
  "    }",
  "  ]",
  "}",
})
h.write(tmp .. "/.vscode/tasks.json", {
  "{",
  '  "version": "2.0.0",',
  '  "tasks": [{ "label": "build-api", "command": "echo", "args": ["ok"] }]',
  "}",
})

local loaded, err = launch.load_launch_json(tmp)
h.ok(err == nil and loaded ~= nil, "loads .vscode/launch.json")
h.eq(#loaded.configurations, 2, "two configurations parsed")
h.eq(#loaded.compounds, 1, "one compound parsed")

local ctx = launch.build_context(tmp, tmp .. "/src/index.ts")
local resolved = launch.resolve_config(loaded.configurations[1], ctx)
h.eq(resolved.type, "pwa-node", "normalizes node -> pwa-node")
h.eq(resolved.program, tmp .. "/src/index.ts", "expands ${workspaceFolder}")
h.eq(resolved.env.PORT, "4040", "loads PORT from envFile and expands ${env:PORT}")
h.eq(resolved.env.GREETING, "hello world", "strips quotes and export prefix in envFile")
h.eq(resolved.env.INLINE, "abc", "strips trailing inline comment in unquoted envFile value")
h.ok(launch.find_task("build-api", tmp) ~= nil, "loads task from tasks.json")

h.section("zero-config JS/TS + Vite + Bun detection")
local js_ws = h.tmpdir()
h.write(js_ws .. "/package.json", {
  '{ "name": "web-app", "scripts": { "dev": "vite", "test": "vitest" } }',
})
h.write(js_ws .. "/bun.lock", "")
h.write(js_ws .. "/vite.config.ts", "export default {}")

local detected = adapters.detect_configs(js_ws, js_ws .. "/src/main.ts")
h.ok(#detected.configurations >= 4, "generates JS/TS/Bun/Vite configurations")
h.eq(#detected.compounds, 1, "generates Vite Full-Stack compound")
h.eq(adapters.detect_pkg_manager(js_ws), "bun", "detects bun from bun.lock")

h.section("zero-config Rust detection")
local rs_ws = h.tmpdir()
h.write(rs_ws .. "/Cargo.toml", {
  "[package]",
  'name = "my_crate"',
  'version = "0.1.0"',
})
local rs_detected = adapters.detect_configs(rs_ws, rs_ws .. "/src/main.rs")
h.ok(#rs_detected.configurations >= 2, "generates Rust codelldb configs")
h.ok(rs_detected.configurations[1].program:find("target/debug/my_crate") ~= nil, "uses Cargo package name for binary path")

h.finish()
