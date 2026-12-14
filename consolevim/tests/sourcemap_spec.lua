local h = require("tests.helpers")
local sourcemap = require("consolevim.sourcemap")

h.section("VLQ decoding")
local v1 = sourcemap.decode_vlq("AAAA")
h.eq(table.concat(v1, ","), "0,0,0,0", "decodes AAAA to 0,0,0,0")
local v2 = sourcemap.decode_vlq("CAAC")
h.eq(table.concat(v2, ","), "1,0,0,1", "decodes signed VLQ deltas")

h.section("Source Map v3 lookup")
-- Generated line 1: genCol=0 -> src[0] line=1 col=0; genCol=10 -> src[0] line=5 col=4
local parsed = sourcemap.parse_map({
  version = 3,
  sources = { "src/App.tsx" },
  sourceRoot = "/app",
  mappings = "AAAA;UAII",
})

local pos1 = sourcemap.original_position_for(parsed, 1, 0)
h.ok(pos1 ~= nil, "resolves line 1")
h.eq(pos1.source, "/app/src/App.tsx", "prepends sourceRoot")
h.eq(pos1.line, 1, "maps generated line 1 -> original line 1")

local pos2 = sourcemap.original_position_for(parsed, 2, 12)
h.ok(pos2 ~= nil, "resolves line 2")
h.eq(pos2.line, 5, "maps generated line 2 -> original line 5")
h.eq(pos2.col, 4, "maps generated col -> original col 4")

h.section("inline base64 map")
local raw_json = vim.json.encode({
  version = 3,
  sources = { "index.ts" },
  mappings = "AAAA",
})
local inline_uri = "data:application/json;charset=utf-8;base64," .. vim.base64.encode(raw_json)
local inl = sourcemap.decode_inline_map(inline_uri)
h.ok(inl ~= nil and inl.sources[1] == "index.ts", "decodes inline data:application/json;base64 source map")

h.section("URL and Vite/Next path normalization")
local ws = "/tmp/my-web-app"
h.eq(sourcemap.normalize_path("http://localhost:5173/src/main.ts?t=999", ws), ws .. "/src/main.ts", "strips Vite URL & query")
h.eq(sourcemap.normalize_path("webpack-internal:///./src/App.tsx", ws), ws .. "/src/App.tsx", "strips webpack-internal prefix")
h.eq(sourcemap.normalize_path("/@fs/opt/pkg/index.js", ws), "/opt/pkg/index.js", "strips Vite /@fs/ prefix")
h.eq(sourcemap.normalize_path("file:///tmp/foo.js", ws), "/tmp/foo.js", "strips file:// scheme")
h.eq(
  sourcemap.normalize_path("turbopack:///[project]/src/components/Navigation.tsx", ws),
  ws .. "/src/components/Navigation.tsx",
  "strips Next.js turbopack:///[project]/ prefix"
)
h.eq(
  sourcemap.normalize_path("webpack://_N_E/./src/app/%5Bid%5D/page.tsx", ws),
  ws .. "/src/app/[id]/page.tsx",
  "strips Next.js webpack://_N_E/ and percent-decodes [id]"
)
h.eq(
  sourcemap.normalize_path("(app-pages-browser)/./src/components/Nav.tsx", ws),
  ws .. "/src/components/Nav.tsx",
  "strips Next.js route group prefix"
)
h.eq(
  sourcemap.normalize_path("[project]/src/app/page.tsx", ws),
  ws .. "/src/app/page.tsx",
  "strips bare [project]/ prefix"
)
h.eq(
  sourcemap.normalize_path("../../src/shared/components/Navigation.tsx", ws),
  ws .. "/src/shared/components/Navigation.tsx",
  "strips leading ../ segments"
)

h.finish()
