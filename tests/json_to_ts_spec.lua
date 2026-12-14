-- Specs for lib/json_to_ts.lua (JSON / object literal -> TypeScript types).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/json_to_ts_spec.lua
--
-- Every case asserts the exact generated TypeScript output, and the command
-- cases assert the buffer effects through the public `:JsonToTs` interface.

vim.opt.rtp:prepend(vim.fn.getcwd())

local failures, total = {}, 0

local function trim(s)
  return (tostring(s):gsub("^%s*\n", ""):gsub("%s*$", ""))
end

local function eq(actual, expected, name)
  total = total + 1
  if trim(actual) == trim(expected) then
    return true
  end
  failures[#failures + 1] = string.format(
    "%s\n  --- expected ---\n%s\n  --- actual ---\n%s",
    name,
    trim(expected),
    trim(actual)
  )
  return false
end

local function ok(cond, name, detail)
  total = total + 1
  if cond then
    return true
  end
  failures[#failures + 1] = name .. (detail and ("\n  " .. detail) or "")
  return false
end

local loaded, mod = pcall(require, "lib.json_to_ts")
if not loaded then
  print("FAIL: lib.json_to_ts is not loadable: " .. tostring(mod))
  os.exit(1)
end

local convert = mod.convert

-- ── R1: primitives through strict JSON ────────────────────────────────────
eq(
  convert([[{"id": 25, "name": "pikachu", "is_default": true, "weight": 6.0, "moves": null}]], { name = "Pokemon" }),
  [[
export interface Pokemon {
  id: number;
  name: string;
  is_default: boolean;
  weight: number;
  moves: null;
}]],
  "R1 primitives map to TS primitives and null stays null"
)

-- ── R2: the requested lenient object literal (bare keys, double quotes) ───
eq(
  convert([[{back_shiny: "asdfsadfsadfsd"}]], { name = "Pokemon" }),
  [[
export interface Pokemon {
  back_shiny: string;
}]],
  "R2 object literal with bare key becomes { back_shiny: string }"
)
eq(
  convert([[{ back_default: 'x.png', count: 2, ok: false }]], { name = "Sprite" }),
  [[
export interface Sprite {
  back_default: string;
  count: number;
  ok: boolean;
}]],
  "R2 single quotes, bare keys and trailing comma are accepted"
)
eq(
  convert([[
// a JSONC sample
{ back_shiny = undefined, /* lua-ish separator */ front: "a.png" }
]], { name = "Sprite" }),
  [[
export interface Sprite {
  back_shiny: null;
  front: string;
}]],
  "R2 comments, '=' separators and undefined are accepted"
)
eq(
  convert([[const raw = { back_shiny: "a.png" };]], { name = "Sprite" }),
  [[
export interface Sprite {
  back_shiny: string;
}]],
  "R2 a copied 'const x = {...};' statement converts"
)

-- ── R3: nested objects get their own interfaces ───────────────────────────
eq(
  convert(
    [[{"id": 1, "sprites": {"front": "a.png", "other": {"dream": null}}, "types": [{"slot": 1, "type": {"name": "electric"}}]}]],
    { name = "Pokemon" }
  ),
  [[
export interface Pokemon {
  id: number;
  sprites: PokemonSprites;
  types: PokemonTypes[];
}

export interface PokemonSprites {
  front: string;
  other: PokemonSpritesOther;
}

export interface PokemonSpritesOther {
  dream: null;
}

export interface PokemonTypes {
  slot: number;
  type: PokemonTypesType;
}

export interface PokemonTypesType {
  name: string;
}]],
  "R3 nested objects become nested interfaces named after their path"
)

-- ── R4: array of objects merges shapes, infers null unions and optionals ──
eq(
  convert(
    [[
[
  {"id": 1, "name": "bulbasaur", "sprite": null},
  {"id": 2, "sprite": "b.png"}
]
]],
    { name = "Pokemons" }
  ),
  [[
export type Pokemons = PokemonsItem[];

export interface PokemonsItem {
  id: number;
  name?: string;
  sprite: string | null;
}]],
  "R4 array elements merge: missing keys become optional, null widens to T | null"
)

-- ── R5: arrays ────────────────────────────────────────────────────────────
eq(convert('["a", "b"]', { name = "Tags" }), "export type Tags = string[];", "R5 array of primitives")
eq(convert("[]", { name = "Empty" }), "export type Empty = unknown[];", "R5 empty array is unknown[]")
eq(
  convert([[{"tags": [], "scores": [1, 2.5]}]], { name = "Root" }),
  [[
export interface Root {
  tags: unknown[];
  scores: number[];
}]],
  "R5 empty nested array is unknown[], numeric array is number[]"
)
eq(
  convert([[ [1, "a", true] ]], { name = "Mixed" }),
  "export type Mixed = (number | string | boolean)[];",
  "R5 mixed array becomes a parenthesised union"
)

-- ── R6: several samples merged (the null-or-the-other-type case) ──────────
eq(
  convert(
    [[
{back_shiny: "x", id: 1}
{back_shiny: null, name: "pikachu"}
]],
    { name = "Root" }
  ),
  [[
export interface Root {
  back_shiny: string | null;
  id?: number;
  name?: string;
}]],
  "R6 merging two samples widens null to string | null and marks missing keys optional"
)

-- ── R7: property names that are not TS identifiers get quoted ─────────────
eq(
  convert([[{"back-shiny": 1, "ok": 2, "with space": "x"}]], { name = "Root" }),
  [[
export interface Root {
  "back-shiny": number;
  ok: number;
  "with space": string;
}]],
  "R7 non identifier keys are quoted"
)

-- ── R8: roots that are not objects ────────────────────────────────────────
eq(convert([["hola"]], { name = "Root" }), "export type Root = string;", "R8 string root is a type alias")
eq(convert([[null]], { name = "Root" }), "export type Root = null;", "R8 null root is a type alias")
eq(convert([[{}]], { name = "Root" }), "export interface Root {}", "R8 empty object root")

-- ── R9: options ───────────────────────────────────────────────────────────
eq(
  convert([[{"a": 1}]], { name = "root name", export = false }),
  [[
interface RootName {
  a: number;
}]],
  "R9 export=false drops the export keyword and the name is pascal cased"
)

-- ── R10: invalid input raises with a position and nothing is generated ────
local bad_ok, bad_err = pcall(convert, [[{oops: }]], { name = "Root" })
ok(not bad_ok, "R10 invalid value raises")
ok(tostring(bad_err):find("line 1", 1, true) ~= nil, "R10 error names the line", tostring(bad_err))
local junk_ok, junk_err = pcall(convert, [[{a: 1} %%%]], { name = "Root" })
ok(not junk_ok, "R10 trailing junk raises instead of being ignored", tostring(junk_err))
local empty_ok = pcall(convert, "   ", { name = "Root" })
ok(not empty_ok, "R10 blank input raises")

-- ── R11: :JsonToTs replaces a range in place ──────────────────────────────
local plugin_ok, plugin_err = pcall(vim.cmd, "runtime plugin/json_to_ts.lua")
if not plugin_ok then
  failures[#failures + 1] = "plugin/json_to_ts.lua is not loadable: " .. tostring(plugin_err)
  total = total + 1
end

if plugin_ok then
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "const raw = {back_shiny: \"a.png\"};" })
  vim.cmd("1JsonToTs Pokemon")
  eq(
    table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"),
    [[
export interface Pokemon {
  back_shiny: string;
}]],
    "R11 range command replaces the selected lines in place"
  )

  -- ── R12: whole buffer without range opens the result in a split ─────────
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { '{"name": "pikachu"}' })
  vim.cmd("JsonToTs")
  local split_buf = vim.api.nvim_get_current_buf()
  ok(
    vim.fn.bufname(split_buf) ~= "" or vim.bo[split_buf].buftype == "nofile",
    "R12 conversion opens a scratch buffer instead of clobbering the source"
  )
  eq(
    table.concat(vim.api.nvim_buf_get_lines(split_buf, 0, -1, false), "\n"),
    [[
export interface Root {
  name: string;
}]],
    "R12 split buffer holds the generated types"
  )
  eq(vim.bo[split_buf].filetype, "typescript", "R12 split buffer uses the typescript filetype")

  -- ── R13: failures leave the buffer untouched ────────────────────────────
  vim.cmd("enew")
  local original = { "{oops: }" }
  vim.api.nvim_buf_set_lines(0, 0, -1, false, original)
  local notifications = {}
  local real_notify = vim.notify
  vim.notify = function(msg, level)
    notifications[#notifications + 1] = { msg = msg, level = level }
  end
  local ran, run_err = mod.run({ range = 0, line1 = 1, line2 = 1, bang = true, args = "" })
  vim.cmd("JsonToTs!")
  vim.notify = real_notify
  ok(not ran, "R13 invalid content makes run() report failure", tostring(run_err))
  ok(#notifications >= 1, "R13 invalid content is reported to the user")
  ok(
    notifications[1] and notifications[1].level == vim.log.levels.ERROR,
    "R13 the report is an error level notification",
    notifications[1] and tostring(notifications[1].level)
  )
  eq(
    table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"),
    table.concat(original, "\n"),
    "R13 invalid content leaves the buffer unchanged"
  )
end

-- ── summary ───────────────────────────────────────────────────────────────
if #failures > 0 then
  print(("\n%d/%d checks failed\n"):format(#failures, total))
  for _, f in ipairs(failures) do
    print("✗ " .. f .. "\n")
  end
  os.exit(1)
end

print(("all %d checks passed"):format(total))
os.exit(0)
