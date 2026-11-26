-- Specs for lib/react_props.lua (floating panel with the props of the JSX
-- component under the cursor).
--
-- Run from the nvim config root:
--   nvim -l tests/react_props_spec.lua
--
-- Everything is asserted through the public interface: `collect()` for the
-- parsed model, `render()` for the panel body, and `:ReactProps` / the keymap
-- for the buffer and window effects. Nothing here reads module internals.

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

local loaded, mod = pcall(require, "lib.react_props")
if not loaded then
  print("FAIL: lib.react_props is not loadable: " .. tostring(mod))
  os.exit(1)
end

-- ───────────────────────────── harness helpers ─────────────────────────────

--- Create a scratch tsx buffer with `lines` and put the cursor at `row`/`col`
--- (1-indexed row, 0-indexed column, the nvim_win_set_cursor convention).
local function setup(lines, row, col)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "typescriptreact"
  vim.api.nvim_set_current_buf(buf)
  if row then
    vim.api.nvim_win_set_cursor(0, { row, col or 0 })
  end
  return buf
end

--- Cursor position of the first occurrence of `needle` in the buffer.
local function find(buf, needle)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, line in ipairs(lines) do
    local s = line:find(needle, 1, true)
    if s then
      return i, s - 1 + math.floor(#needle / 2)
    end
  end
  error(("needle %q not found"):format(needle))
end

--- Put the cursor in the middle of the first occurrence of `needle`.
local function at(buf, needle)
  local row, col = find(buf, needle)
  vim.api.nvim_win_set_cursor(0, { row, col })
  return row, col
end

--- collect() at the current cursor position, which is how the keymap calls it.
local function at_cursor(buf)
  local cursor = vim.api.nvim_win_get_cursor(0)
  return mod.collect(buf, cursor[1] - 1, cursor[2])
end

local function usage_of(model)
  local out = {}
  for _, p in ipairs(model.props or {}) do
    if p.kind == "spread" then
      out[#out + 1] = "{..." .. p.spread .. "}"
    elseif p.value == nil then
      out[#out + 1] = p.name
    else
      out[#out + 1] = p.name .. "=" .. p.value
    end
  end
  return table.concat(out, " ")
end

local function declared_of(model)
  local out = {}
  for _, d in ipairs((model.definition or {}).declared or {}) do
    out[#out + 1] = d.name .. (d.optional and "?" or "!") .. (d.type and (":" .. d.type) or "")
  end
  return table.concat(out, " ")
end

local function close_panel()
  mod.close()
  pcall(vim.cmd, "only")
end

-- ─────────────────────── S1/S2: usage under the cursor ───────────────────────

do
  local buf = setup({ 'const A = () => <Button variant="primary" onPress={go} disabled />;' })
  at(buf, "Button")
  local model, reason = at_cursor(buf)
  ok(model ~= nil, "S1: collect returns a model over a self-closing element", tostring(reason))
  if model then
    eq(model.component, "Button", "S1: component name under the cursor")
    eq(usage_of(model), [[variant="primary" onPress=go disabled]], "S2: usage props with their source text")
  end
  close_panel()
end

do
  local buf = setup({ "const A = () => <Button x={1} {...rest} y />;" })
  at(buf, "...rest")
  local model = at_cursor(buf)
  ok(model ~= nil, "S2: collect works when the cursor sits on a spread")
  if model then
    eq(usage_of(model), "x=1 {...rest} y", "S2: spread attributes are reported, not dropped")
  end
  close_panel()
end

do
  local buf = setup({ '<Button variant="primary">', "  hi", "</Button>" })
  at(buf, "<Button")
  local model = at_cursor(buf)
  ok(model ~= nil, "S1: collect resolves the opening tag of an element with children")
  if model then
    eq(usage_of(model), [[variant="primary"]], "S2: props of an element with children")
  end
  close_panel()
end

do
  local buf = setup({ "local x = 1" })
  vim.bo[buf].filetype = "typescriptreact"
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  local model, reason = mod.collect(buf, 0, 2)
  ok(model == nil, "S5: no model when the cursor is not on a JSX element")
  ok(type(reason) == "string" and #reason > 0, "S5: the miss carries an explanatory reason", tostring(reason))
  close_panel()
end

do
  local buf = setup({ "const A = <Button />" })
  vim.bo[buf].filetype = "lua" -- a filetype whose JSX cannot be parsed as tsx
  local model, reason = mod.collect(buf, 0, 12)
  ok(model == nil, "S5: no model for a buffer whose filetype has no tsx parser", tostring(model))
  ok(
    type(reason) == "string" and reason:find("parser") ~= nil,
    "S5: the reason names the missing parser",
    tostring(reason)
  )
  close_panel()
end

-- ──────────────────── S2: definition resolved in this buffer ────────────────────

local DEFINITION_SRC = {
  "interface ButtonProps {",
  '  variant?: "primary" | "ghost"',
  "  onPress: () => void",
  "  disabled?: boolean",
  "}",
  "",
  "function Button({ variant, onPress }: ButtonProps) {",
  "  return null",
  "}",
  "",
  "export const App = () => <Button variant=\"primary\" onPress={go} />",
}

do
  local buf = setup(DEFINITION_SRC)
  at(buf, "<Button")
  local model = at_cursor(buf)
  ok(model ~= nil, "S2: collect resolves a component defined in the same buffer")
  if model and model.definition then
    eq(model.definition.type_name, "ButtonProps", "S2: the props type of the definition")
    eq(
      declared_of(model),
      'variant?:"primary" | "ghost" onPress!:() => void disabled?:boolean',
      "S2: declared props keep their optionality and their type text"
    )
    eq(model.definition.kind, "function", "S2: the definition kind is reported")
  else
    ok(false, "S2: definition found in the same buffer", tostring(model and model.reason))
  end
  close_panel()
end

do
  -- type alias + arrow function, with a default value in the destructuring
  local buf = setup({
    "type CardProps = { title: string; count?: number }",
    'const Card = ({ title, count = 0 }: CardProps) => <div />',
    "export const A = () => <Card title=\"hi\" count={c} />",
  })
  at(buf, "<Card")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: an arrow function assigned to a const resolves")
  if model and model.definition then
    eq(model.definition.kind, "arrow", "S2: arrow function definition kind")
    eq(declared_of(model), "title!:string count?:number", "S2: props declared by a type alias")
  end
  close_panel()
end

do
  -- destructured params without any type annotation: names are still useful
  local buf = setup({
    "function Stat({ label, value }) {",
    "  return null",
    "}",
    "export const A = () => <Stat label=\"x\" />",
  })
  at(buf, "<Stat")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: untyped destructuring still yields declared names")
  if model and model.definition then
    eq(model.definition.type_name, nil, "S2: no type name is invented for untyped params")
    eq(declared_of(model), "label! value!", "S2: declared names without types")
  end
  close_panel()
end

do
  -- S4: imported, not defined here -> honest miss, no file following
  local buf = setup({
    'import { Button } from "./button"',
    "",
    "export const A = () => <Button size=\"lg\" />",
  })
  at(buf, "<Button")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4: usage still works for a component defined elsewhere")
  if model then
    ok(model.definition == nil, "S4: no definition is fabricated for an imported component")
    ok(
      type(model.reason) == "string" and model.reason:find("buffer", 1, true) ~= nil,
      "S4: the reason says the definition is not in this buffer",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4: never reach for the LSP or a shell while collecting
  local buf = setup({
    "interface BProps { size: string }",
    "function Button(props: BProps) { return null }",
    "export const A = () => <Button size=\"lg\" />",
  })
  at(buf, "<Button")
  local saved_lsp, saved_system = vim.lsp.buf_request_all, vim.fn.system
  vim.lsp.buf_request_all = function()
    error("S4 violated: collect called vim.lsp.buf_request_all")
  end
  vim.fn.system = function()
    error("S4 violated: collect shelled out")
  end
  local model, reason = at_cursor(buf)
  vim.lsp.buf_request_all, vim.fn.system = saved_lsp, saved_system
  ok(model ~= nil, "S4: collect stays inside the buffer (no LSP, no shell)", tostring(reason))
  if model and model.definition then
    eq(model.definition.type_name, "BProps", "S4: a parameter annotation resolves without the LSP")
  end
  close_panel()
end

-- ───────────────────────────── S2/S5: rendering ─────────────────────────────

do
  local buf = setup({
    "interface ButtonProps {",
    "  variant?: string",
    "  onPress: () => void",
    "}",
    "function Button({ variant }: ButtonProps) { return null }",
    "export const A = () => <Button variant=\"primary\" size=\"lg\" />",
  })
  at(buf, "<Button")
  local model = at_cursor(buf)
  local out = table.concat(mod.render(model), "\n")
  ok(out:find("Button", 1, true) ~= nil, "S2: the panel header names the component", out)
  ok(out:find("USAGE", 1, true) ~= nil, "S2: the panel has a usage block", out)
  ok(out:find("DECLARED", 1, true) ~= nil, "S2: the panel has a declared block", out)
  ok(out:find("passed", 1, true) ~= nil and out:find("variant", 1, true) ~= nil, "S2: a passed prop is marked", out)
  ok(
    out:find("missing", 1, true) ~= nil and out:find("onPress", 1, true) ~= nil,
    "S2: a declared-but-absent required prop is marked missing",
    out
  )
  ok(
    out:find("extra", 1, true) ~= nil and out:find("size", 1, true) ~= nil,
    "S2: a prop passed but not declared is marked extra",
    out
  )
  close_panel()
end

do
  local buf = setup({
    'import { Button } from "./button"',
    "export const A = () => <Button size=\"lg\" />",
  })
  at(buf, "<Button")
  local model = at_cursor(buf)
  local out = table.concat(mod.render(model), "\n")
  ok(
    out:find("not defined in this buffer", 1, true) ~= nil,
    "S5: the panel says the definition is not in this buffer instead of showing an empty frame",
    out
  )
  ok(out:find("size", 1, true) ~= nil, "S5: usage is still shown for an unresolved component", out)
  close_panel()
end

do
  -- a spread makes "missing" unknowable; the panel must not claim certainty
  local buf = setup({
    "interface P { a?: string; b: string }",
    "function C(props: P) { return null }",
    "export const A = () => <C {...rest} />",
  })
  at(buf, "<C ")
  local model = at_cursor(buf)
  local out = table.concat(mod.render(model), "\n")
  ok(
    out:find("maybe", 1, true) ~= nil,
    "S5: with a spread in play, absent props are reported as maybe, not missing",
    out
  )
  close_panel()
end

do
  -- optional props that the site does not pass must not be flagged as missing
  local buf = setup({
    "interface P { tone?: string; id: string }",
    "function Chip(props: P) { return null }",
    'export const A = () => <Chip id="x" data-testid="chip" />',
  })
  at(buf, "<Chip")
  local model = at_cursor(buf)
  local out = table.concat(mod.render(model), "\n")
  ok(
    out:find("absent", 1, true) ~= nil and out:find("tone", 1, true) ~= nil,
    "S2: a declared optional prop that is not passed reads absent, not missing",
    out
  )
  ok(
    not out:find("missing", 1, true),
    "S2: nothing required is reported missing when every required prop is passed",
    out
  )
  ok(
    out:find('data%-testid%s+"chip"') ~= nil,
    "S2: long prop names stay aligned with their value",
    out
  )
  ok(
    out:find('data%-testid"chip"') == nil,
    "S2: a long prop name never runs into its value",
    out
  )
  close_panel()
end

do
  -- a props list taller than the screen must not be clipped in silence
  local many = { "Many  ·  line 1" }
  for i = 1, 300 do
    many[#many + 1] = "  passed   prop" .. i
  end
  local win = mod.open(many)
  local body = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
  ok(#body < #many, "S5: an overlong panel is cut to the screen", (#body .. " of " .. #many))
  ok(
    body[#body]:find("more line", 1, true) ~= nil,
    "S5: a cut panel says how many lines it left out instead of clipping silently",
    tostring(body[#body])
  )
  local cfg = vim.api.nvim_win_get_config(win)
  ok(cfg.height <= vim.o.lines, "S5: the panel height fits the screen", tostring(cfg.height))
  close_panel()
end

-- ───────────────────────── S1/S3: the floating panel ────────────────────

do
  local buf = setup({
    "interface P { size: string }",
    "function Button(props: P) { return null }",
    "export const A = () => <Button size=\"lg\" />",
  })
  at(buf, "<Button")
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  vim.cmd("ReactProps")
  local win = vim.fn.win_getid()
  -- find the float among all windows
  local float
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if w ~= vim.api.nvim_get_current_win() then
      local cfg = vim.api.nvim_win_get_config(w)
      if cfg.relative ~= "" then
        float = w
      end
    end
  end
  ok(float ~= nil, "S1: :ReactProps opens a floating window")
  if float then
    local b = vim.api.nvim_win_get_buf(float)
    local body = table.concat(vim.api.nvim_buf_get_lines(b, 0, -1, false), "\n")
    eq(vim.bo[b].filetype, "react_props", "S1: the panel buffer has its own filetype")
    ok(body:find("Button", 1, true) ~= nil, "S1: the float shows the component", body)
    local cfg = vim.api.nvim_win_get_config(float)
    ok(cfg.border ~= nil and #cfg.border > 0, "S1: the float has a border")
    -- nvim >= 0.11 normalizes relative="cursor" to relative="win" plus the
    -- 1000 cursor sentinel, so accept both spellings of "anchored to cursor".
    ok(
      cfg.relative == "cursor" or cfg.win == 1000,
      "S1: the float is anchored to the cursor, not to the editor",
      ("relative=%s win=%s"):format(tostring(cfg.relative), tostring(cfg.win))
    )
    ok(
      vim.api.nvim_get_current_win() ~= float,
      "S1: the panel does not steal focus from the code"
    )
  end

  -- S3: the same keymap closes it
  vim.cmd("ReactProps")
  local still_open = false
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(w).relative ~= "" then
      still_open = true
    end
  end
  ok(not still_open, "S3: running :ReactProps again closes the panel")
  close_panel()
end

do
  local buf = setup({ "local x = 1" })
  vim.bo[buf].filetype = "typescriptreact"
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  vim.cmd("ReactProps")
  local float
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(w).relative ~= "" then
      float = w
    end
  end
  ok(float ~= nil, "S5: the panel opens even off a JSX element, so it can explain itself")
  if float then
    local body = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false), "\n")
    ok(body:find("JSX", 1, true) ~= nil, "S5: the panel explains that the cursor is not on a JSX element", body)
  end
  close_panel()
end

do
  -- S3: the keymap exists and toggles; no CursorHold autocmd is registered
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  local mappings = vim.api.nvim_get_keymap("n")
  -- in `nvim -l` the user config is not loaded, so mapleader is nil and
  -- `<leader>rp` is stored as `\rp`; match the resolved lhs by its suffix.
  local found = false
  for _, m in ipairs(mappings) do
    if m.lhs:match("rp$") and tostring(m.desc):find("React props", 1, true) then
      found = true
    end
  end
  ok(found, "S3: a normal-mode <leader>rp keymap opens the panel")

  local has_cursorhold = false
  for _, au in ipairs(vim.api.nvim_get_autocmds({})) do
    local ev = au.event
    if (ev == "CursorHold" or ev == "CursorHoldI") and tostring(au.desc):find("React Props") then
      has_cursorhold = true
    end
  end
  ok(not has_cursorhold, "S3: no CursorHold autocmd drives the panel")
  close_panel()
end

-- ─────────────────────────────── report ───────────────────────────────

if #failures > 0 then
  for _, f in ipairs(failures) do
    print("✗ " .. f)
  end
  print(("\n%d/%d checks failed"):format(#failures, total))
  os.exit(1)
end

print(("all %d checks passed"):format(total))
os.exit(0)
