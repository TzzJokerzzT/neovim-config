local h = require("tests.helpers")
local config = require("consolevim.config")
local server = require("consolevim.server")
local store = require("consolevim.store")
local vtext = require("consolevim.ui.virtual_text")

local ws = h.tmpdir()
local disc_dir = h.tmpdir()
config.setup({
  host = "127.0.0.1",
  port = 0,
  discovery_dir = disc_dir,
})
store.reset_all()

h.section("start embedded vim.uv server on ephemeral port")
local ok, err = server.start({ port = 0, workspace = ws })
h.ok(ok and err == nil, "server starts cleanly on ephemeral port")
local addr = server.address()
h.ok(addr ~= nil and addr.port > 0, "assigned valid TCP port: " .. tostring(addr and addr.port))

local disc_files = vim.fn.glob(disc_dir .. "/*.json", false, true)
h.ok(#disc_files >= 1, "writes discovery JSON file")

h.section("E2E Node preload capture with loops, nested objects, and circular refs")
local script_path = ws .. "/app.js"
h.write(script_path, {
  "const circular = { name: 'root' };",
  "circular.self = circular;",
  "for (let i = 0; i < 3; i++) {",
  "  console.log('tick', i, { nested: { ok: true } });",
  "}",
  "console.warn('circular_check', circular);",
  "console.error('boom_err');",
})

local preload = h.root .. "/runtime/preload.cjs"
local done = false
local exit_code = -1

vim.system({ "node", "--require", preload, script_path }, {
  cwd = ws,
  env = {
    CONSOLEVIM_HOST = addr.host,
    CONSOLEVIM_PORT = tostring(addr.port),
    CONSOLEVIM_WORKSPACE = ws,
  },
}, function(res)
  exit_code = res.code
  done = true
end)

local finished = vim.wait(4000, function()
  local lb4 = store.get_line(script_path, 4)
  local lb7 = store.get_line(script_path, 7)
  return done and lb4 ~= nil and lb4.count == 3 and lb7 ~= nil
end, 20)

h.ok(finished, "node script exited and all NDJSON events arrived")
h.eq(exit_code, 0, "node script exited with code 0 (socket.unref did not hang)")

local lb4 = store.get_line(script_path, 4)
h.ok(lb4 ~= nil and lb4.count == 3, "captures loop hit count x3 on exact line 4")
h.eq(lb4.entries[3].args[2].preview, "2", "captures loop argument value on 3rd iteration")
h.eq(lb4.entries[3].args[3].children[1].key, "nested", "captures nested object children")

local lb6 = store.get_line(script_path, 6)
h.ok(lb6 ~= nil and lb6.entries[1].level == "warn", "captures console.warn on line 6")
h.ok(lb6.entries[1].preview:find("%[Circular%]") ~= nil, "handles circular references safely")

local lb7 = store.get_line(script_path, 7)
h.ok(lb7 ~= nil and lb7.entries[1].level == "error", "captures console.error on line 7")

h.section("E2E bin/consolevim wrapper with discovery file auto-resolution")
local script2 = ws .. "/cli_test.js"
h.write(script2, {
  "console.info('via-wrapper', { portAuto: true });",
})
local cli_done = false
local cli_code = -1
vim.system({ h.root .. "/bin/consolevim", "node", script2 }, {
  cwd = ws,
  env = {
    CONSOLEVIM_DISCOVERY_DIR = disc_dir,
    CONSOLEVIM_WORKSPACE = ws,
  },
}, function(res)
  cli_code = res.code
  cli_done = true
end)

local cli_ok = vim.wait(4000, function()
  return cli_done and store.get_line(script2, 1) ~= nil
end, 20)
h.ok(cli_ok and cli_code == 0, "bin/consolevim wrapper auto-discovers port and delivers log")

h.section("renders extmarks onto loaded buffer after E2E capture")
local bufnr = vim.fn.bufadd(script_path)
vim.fn.bufload(bufnr)
vtext.render_buffer(bufnr)
local marks = vim.api.nvim_buf_get_extmarks(bufnr, vtext.namespace(), 0, -1, {})
h.eq(#marks, 3, "renders 3 EOL extmarks (lines 4, 6, 7)")

h.section("verify cdp-bridge.mjs source map lookup and Next.js stack walking")
local js_code = string.format("import { parseSourceMap, lookupOriginal, resolveUserFrame, cleanConsoleArgs } from %q;\n", h.root .. "/runtime/cdp-bridge.mjs")
  .. [[
const m = parseSourceMap({ version: 3, sources: ["turbopack:///[project]/src/components/Navigation.tsx"], mappings: "AAAA" });
const p = lookupOriginal(m, 1, 0);
if (!p || p.source !== "turbopack:///[project]/src/components/Navigation.tsx" || p.line !== 1) process.exit(1);

const scripts = new Map([
  ["s_next", { url: "http://localhost:3000/_next/static/chunks/node_modules_next_dist_f3530cac._.js", mapPromise: Promise.resolve(null) }],
  ["s_user", {
    url: "http://localhost:3000/_next/static/chunks/node_modules_next_src_Nav.js",
    mapPromise: Promise.resolve(parseSourceMap({
      version: 3,
      sources: ["[project]/src/components/Navigation.tsx"],
      mappings: ";".repeat(18) + "AAAA"
    }))
  }]
]);

const stackTrace = {
  callFrames: [
    { scriptId: "s_next", url: "http://localhost:3000/_next/static/chunks/node_modules_next_dist_f3530cac._.js", lineNumber: 2297, columnNumber: 10, functionName: "console.log" },
    { scriptId: "s_user", url: "http://localhost:3000/_next/static/chunks/node_modules_next_src_Nav.js", lineNumber: 18, columnNumber: 0, functionName: "Navigation" }
  ]
};

const resolved = await resolveUserFrame(stackTrace, scripts);
if (resolved.file !== "[project]/src/components/Navigation.tsx" || resolved.line !== 1) {
  console.error("Unexpected resolved frame:", resolved);
  process.exit(2);
}

const cleaned = cleanConsoleArgs([
  { type: "string", preview: JSON.stringify("%c%s%c") },
  { type: "string", preview: JSON.stringify("background: #e6e6e6; color: black") },
  { type: "string", preview: JSON.stringify("Server") },
  { type: "string", preview: JSON.stringify("background: inherit") },
  { type: "string", preview: JSON.stringify("Home page rendered") },
]);
if (cleaned.preview !== "Server Home page rendered") {
  console.error("Unexpected cleaned preview:", cleaned);
  process.exit(3);
}
]]
local sm_check = vim.fn.system({
  "node",
  "--input-type=module",
  "-e",
  js_code,
})
local _ = sm_check
h.eq(vim.v.shell_error, 0, "cdp-bridge.mjs resolveUserFrame & cleanConsoleArgs pass for Next.js RSC and chunks")

server.stop()
h.ok(not server.is_running(), "server stops cleanly")
local remaining = vim.fn.glob(disc_dir .. "/*.json", false, true)
h.eq(#remaining, 0, "removes discovery files on server.stop()")

h.finish()
