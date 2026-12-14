-- Specs for lib/react_props.lua (floating panel with the props of the JSX
-- component under the cursor).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/react_props_spec.lua
--
-- Everything is asserted through the public interface: `collect()` for the
-- parsed model, `render()` for the panel body, and `:ReactProps` / the keymap
-- for the buffer and window effects. Nothing here reads module internals.

vim.opt.rtp:prepend(vim.fn.getcwd())
-- Tree-sitter's compiled `tsx` parser lives in stdpath("data")/site, which
-- `--clean` strips from rtp; append it when present so `--clean -l` works too.
local site = vim.fn.stdpath("data") .. "/site"
if vim.uv.fs_stat(site) then
  vim.opt.rtp:append(site)
end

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

-- S4 stage 2 reads a real file, so the fixtures live on disk, in one scratch
-- directory outside the repo, removed before either exit path.
local scratch = vim.fn.tempname()
vim.fn.mkdir(scratch, "p")

local function cleanup()
  vim.fn.delete(scratch, "rf")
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

--- ``name:type/source`` per usage prop, so both halves of the type rule show.
local function types_of(model)
  local out = {}
  for _, p in ipairs(model.props or {}) do
    local label = p.kind == "spread" and ("..." .. p.spread) or p.name
    out[#out + 1] = ("%s:%s/%s"):format(label, tostring(p.type), tostring(p.type_source))
  end
  return table.concat(out, " ")
end

local function close_panel()
  mod.close()
  pcall(vim.cmd, "only")
end

--- Run `body` with the module's single LSP seam replaced by `fn`, restoring the
--- real one afterwards even when the body fails. One seam, so nothing here
--- reaches into the request plumbing.
local function with_lsp_seam(fn, body)
  local saved = mod._lsp_definition
  mod._lsp_definition = fn
  local ran, a, b = pcall(body)
  mod._lsp_definition = saved
  if not ran then
    error(a, 0)
  end
  return a, b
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
  -- a named type, an inline type literal and plain destructuring all declare
  -- props, but for different reasons: the header must not merge them
  local inline = setup({
    "function Btn({ size }: { size: string }) { return null }",
    'export const A = () => <Btn size="lg" />',
  })
  at(inline, "<Btn")
  local out = table.concat(mod.render(at_cursor(inline)), "\n")
  ok(out:find("inline type", 1, true) ~= nil, "S2: an inline signature is labelled as an inline type", out)
  ok(
    out:find("destructured params", 1, true) == nil,
    "S2: an inline signature is not called destructured params",
    out
  )
  close_panel()
end

do
  local plain = setup({
    "function Stat({ label }) { return null }",
    'export const A = () => <Stat label="x" />',
  })
  at(plain, "<Stat")
  local lines = mod.render(at_cursor(plain))
  local out = table.concat(lines, "\n")
  ok(out:find("destructured", 1, true) ~= nil, "S2: untyped destructuring is labelled as destructured", out)
  ok(out:find("inline type", 1, true) == nil, "S2: untyped destructuring is not called an inline type", out)
  local trailing = false
  for _, line in ipairs(lines) do
    if line:find("%s$") then
      trailing = true
    end
  end
  ok(not trailing, "S2: no rendered line ends in whitespace just because it was padded")
  close_panel()
end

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
  -- an inline object type on the parameter is the whole signature, so props that
  -- are declared but never destructured still show up
  local buf = setup({
    "function Btn({ size }: { size: string; count?: number }) {",
    "  return null",
    "}",
    'export const A = () => <Btn size="lg" />',
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: an inline object type on the parameter resolves")
  if model and model.definition then
    eq(model.definition.type_name, nil, "S2: an inline object type has no name to report")
    eq(declared_of(model), "size!:string count?:number", "S2: an inline object type declares every prop")
    eq(types_of(model), "size:string/declared", "S2: an inline object type gives the usage its type")
  end
  close_panel()
end

do
  -- React.FC<Props> on the declarator is the signature for this component
  local buf = setup({
    "interface Props { size: string }",
    "const Btn: React.FC<Props> = (props) => null",
    'export const A = () => <Btn size="lg" />',
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: React.FC<Props> on the declarator resolves")
  if model and model.definition then
    eq(model.definition.type_name, "Props", "S2: the declarator annotation names the props type")
    eq(declared_of(model), "size!:string", "S2: the declarator annotation declares the props")
    eq(types_of(model), "size:string/declared", "S2: the declarator annotation types the usage")
  end
  close_panel()
end

do
  -- forwardRef<Ref, Props>: the LAST type argument is the props type
  local buf = setup({
    "interface Props { size: string; onPress: () => void }",
    "const Btn = forwardRef<HTMLButtonElement, Props>((props, ref) => null)",
    'export const A = () => <Btn size="lg" />',
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: a forwardRef component resolves")
  if model and model.definition then
    eq(model.definition.type_name, "Props", "S2: forwardRef takes its props type from the last type argument")
    eq(declared_of(model), "size!:string onPress!:() => void", "S2: forwardRef declares the props of Props")
  end
  close_panel()
end

do
  -- memo(...) wraps the component: the arrow inside the call is the component
  local buf = setup({
    "interface Props { size: string }",
    "const Btn = memo((props: Props) => null)",
    'export const A = () => <Btn size="lg" />',
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S2: a memo-wrapped component resolves")
  if model and model.definition then
    eq(declared_of(model), "size!:string", "S2: memo is unwrapped to the component inside it")
  end
  close_panel()
end

do
  -- a bare parameter is the props object, not a prop called `props`
  local buf = setup({
    "function Btn(props) {",
    "  return null",
    "}",
    "export const A = () => <Btn size=\"lg\" />",
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  ok(model ~= nil, "S2: a component with a bare parameter still resolves")
  if model then
    eq(declared_of(model), "", "S2: a bare parameter declares no props")
    ok(
      type(model.reason) == "string" and #model.reason > 0,
      "S2: with no signature the model explains why nothing is declared",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- an inline type on a bare parameter must not smuggle `props` in as a prop
  local buf = setup({
    "function Btn(props: { size: string }) {",
    "  return null",
    "}",
    'export const A = () => <Btn size="lg" />',
  })
  at(buf, "<Btn")
  local model = at_cursor(buf)
  local named = {}
  for _, d in ipairs((model and model.definition or {}).declared or {}) do
    named[d.name] = true
  end
  ok(not named.props, "S2: a bare `props` parameter never becomes a declared prop", declared_of(model))
  eq(declared_of(model), "size!:string", "S2: only the inline signature contributes declared props")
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
    -- the buffer has no name, so stage 2 cannot even try the relative import
    ok(
      type(model.reason) == "string" and model.reason:find("./button", 1, true) ~= nil,
      "S4: the reason names the import it could not follow",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.1: the buffer wins, so the LSP is never asked, and nothing shells out
  local buf = setup({
    "interface BProps { size: string }",
    "function Button(props: BProps) { return null }",
    "export const A = () => <Button size=\"lg\" />",
  })
  at(buf, "<Button")
  local saved_system = vim.fn.system
  vim.fn.system = function()
    error("S4 violated: collect shelled out")
  end
  local ran, model = pcall(function()
    return with_lsp_seam(function()
      error("S4.1 violated: the LSP was asked although this buffer declares the component")
    end, function()
      return at_cursor(buf)
    end)
  end)
  vim.fn.system = saved_system
  ok(ran, "S4.1: a definition in this buffer never consults the LSP", tostring(model))
  if ran and model then
    eq(model.definition and model.definition.origin, "buffer", "S4.1: the definition still comes from the buffer")
    eq(model.definition and model.definition.type_name, "BProps", "S4.1: its signature still resolves")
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
    out:find("DECLARED", 1, true) ~= nil and out:find("./button", 1, true) ~= nil,
    "S5: the panel says why the definition did not resolve instead of showing an empty frame",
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

-- ─────────────── S2: per-prop type and the buffer path ───────────────

do
  -- nothing is declared here, so every type comes from the value itself
  local buf = setup({
    '<C s="x" n={42} b={false} f={(a) => a} o={{a: 1}} arr={[1, 2]} u={someVar} c={true} />',
  })
  at(buf, "<C ")
  local model = at_cursor(buf)
  eq(
    types_of(model),
    "s:string/inferred n:number/inferred b:boolean/inferred f:function/inferred o:object/inferred "
      .. "arr:array/inferred u:unknown/inferred c:boolean/inferred",
    "S2: the type of every passed prop is inferred from its value when nothing is declared"
  )
  close_panel()
end

do
  -- a declared type wins over the inferred one, prop by prop
  local buf = setup({
    "interface P {",
    '  s?: "a" | "b"',
    "  n: number",
    "}",
    "function C(props: P) { return null }",
    'export const A = () => <C s="a" n={1} z="q" />',
  })
  at(buf, "<C ")
  local model = at_cursor(buf)
  eq(
    types_of(model),
    's:"a" | "b"/declared n:number/declared z:string/inferred',
    "S2: declared types are used when they exist and inference fills the rest"
  )
  close_panel()
end

do
  -- a spread has no single type, and shorthand means boolean true
  local buf = setup({ "export const A = () => <C {...rest} disabled />" })
  at(buf, "<C ")
  local model = at_cursor(buf)
  eq(types_of(model), "...rest:spread/inferred disabled:boolean/inferred", "S2: spread and shorthand types")
  close_panel()
end

do
  -- the header names the file, relative to the working directory
  local buf = setup({ "export const A = () => <B />" })
  vim.api.nvim_buf_set_name(buf, vim.fn.getcwd() .. "/src/components/B.tsx")
  at(buf, "<B")
  local out = table.concat(mod.render(at_cursor(buf)), "\n")
  ok(
    out:find("src/components/B.tsx:1", 1, true) ~= nil,
    "S2: the header shows the buffer path with the line",
    out
  )
  close_panel()
end

do
  -- an unnamed buffer has no path to show, and the panel says so
  local buf = setup({ "export const A = () => <B />" })
  at(buf, "<B")
  local model = at_cursor(buf)
  eq(model.path, "[No Name]", "S2: an unnamed buffer reports [No Name] instead of an empty path")
  local out = table.concat(mod.render(model), "\n")
  ok(out:find("[No Name]", 1, true) ~= nil, "S2: the header shows [No Name]", out)
  close_panel()
end

-- ──────────── S6: navigating to the definition in this buffer ────────────

do
  local buf = setup(DEFINITION_SRC)
  at(buf, "<Button")
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  vim.cmd("ReactPropsGoto")
  eq(vim.api.nvim_win_get_cursor(0)[1], 7, "S6: :ReactPropsGoto jumps to the line where the component is defined")
  eq(vim.api.nvim_win_get_cursor(0)[2], 0, "S6: it lands at the start of the definition line")
  close_panel()
end

do
  -- imported component: S4 keeps us in the buffer, so there is nothing to jump to
  local buf = setup({ 'import { B } from "./b"', "export const A = () => <B />" })
  at(buf, "<B")
  local before = vim.api.nvim_win_get_cursor(0)
  local notified = {}
  local saved = vim.notify
  vim.notify = function(msg)
    notified[#notified + 1] = msg
  end
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  vim.cmd("ReactPropsGoto")
  vim.notify = saved
  eq(vim.api.nvim_win_get_cursor(0)[1], before[1], "S6: with no definition in the buffer the cursor does not move")
  ok(
    #notified > 0 and tostring(notified[1]):find('import "./b"', 1, true) ~= nil,
    "S6: and it reports why instead of failing silently",
    tostring(notified[1])
  )
  close_panel()
end

do
  -- off a JSX element: still no movement, still an explanation
  local buf = setup({ "local x = 1" })
  vim.bo[buf].filetype = "typescriptreact"
  vim.api.nvim_win_set_cursor(0, { 1, 2 })
  local notified = {}
  local saved = vim.notify
  vim.notify = function(msg)
    notified[#notified + 1] = msg
  end
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  vim.cmd("ReactPropsGoto")
  vim.notify = saved
  eq(vim.api.nvim_win_get_cursor(0)[1], 1, "S6: off a JSX element the cursor does not move")
  ok(#notified > 0, "S6: off a JSX element it reports why", tostring(notified[1]))
  close_panel()
end

-- ────────── S4 stage 2: the component behind a relative import ──────────

--- A real file in the scratch directory, so resolution hits the filesystem.
local function write_fixture(name, lines)
  local path = scratch .. "/" .. name
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
  return path
end

--- A tsx buffer named inside the scratch directory, cursor on `needle`.
local function site(name, lines, needle)
  local buf = setup(lines)
  vim.api.nvim_buf_set_name(buf, scratch .. "/" .. name)
  at(buf, needle)
  return buf
end

do
  -- S4.2 · named import: the interface and the component live in the target
  local target = write_fixture("btn.tsx", {
    "interface BtnProps {",
    "  size: string",
    '  tone?: "warm" | "cool"',
    "}",
    "",
    "export function Btn({ size }: BtnProps) {",
    "  return null",
    "}",
  })
  local buf = site("named.tsx", {
    'import { Btn } from "./btn.tsx"',
    "",
    'export const A = () => <Btn size="lg" tone="warm" />',
  }, "<Btn")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4.2: collect returns a model for an imported component")
  local definition = model and model.definition
  ok(definition ~= nil, "S4.2: the definition behind a named import resolves", tostring(model and model.reason))
  if definition then
    eq(definition.origin, "import", "S4.2: the definition says it came from an import")
    eq(definition.file, target, "S4.2: the definition carries the absolute path of the target file")
    eq(definition.type_name, "BtnProps", "S4.2: the props type is the one declared in the target file")
    eq(declared_of(model), 'size!:string tone?:"warm" | "cool"', "S4.2: the declared props come from that interface")
    eq(types_of(model), 'size:string/declared tone:"warm" | "cool"/declared', "S4.2: every prop type is declared")
    local out = table.concat(mod.render(model), "\n")
    ok(
      out:find("btn.tsx:6", 1, true) ~= nil,
      "S4.2: the DECLARED header names the target file and its line",
      out
    )
  end
  close_panel()
end

do
  -- S4.2 · default import: there is no name to match, the export says it
  local target = write_fixture("card.tsx", {
    "interface CardProps {",
    "  title: string",
    "}",
    "",
    "export default (props: CardProps) => null",
  })
  local buf = site("default.tsx", {
    'import Card from "./card"',
    'export const A = () => <Card title="hi" />',
  }, "<Card")
  local model = at_cursor(buf)
  local definition = model and model.definition
  ok(definition ~= nil, "S4.2: a default import resolves", tostring(model and model.reason))
  if definition then
    eq(definition.file, target, "S4.2: the default import resolves to the target file")
    eq(definition.line, 5, "S4.2: the unnamed default export is accepted as the component")
    eq(declared_of(model), "title!:string", "S4.2: the default export's annotation declares the props")
    eq(types_of(model), "title:string/declared", "S4.2: the default import types the usage")
  end
  close_panel()
end

do
  -- S4.2 · a specifier without an extension resolves to the .tsx candidate
  local target = write_fixture("widget.tsx", {
    "interface WidgetProps { id: string }",
    "export function Widget(props: WidgetProps) { return null }",
  })
  local buf = site("extless.tsx", {
    'import { Widget } from "./widget"',
    'export const A = () => <Widget id="x" />',
  }, "<Widget")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S4.2: an extensionless specifier resolves", tostring(model and model.reason))
  if model and model.definition then
    eq(model.definition.file, target, "S4.2: ./widget resolves to widget.tsx")
    eq(declared_of(model), "id!:string", "S4.2: the extensionless target declares the props")
  end
  close_panel()
end

do
  -- S4.2 · a directory specifier resolves to its index file
  local target = write_fixture("panel/index.tsx", {
    "interface PanelProps { open?: boolean }",
    "export function Panel(props: PanelProps) { return null }",
  })
  local buf = site("directory.tsx", {
    'import { Panel } from "./panel"',
    'export const A = () => <Panel open />',
  }, "<Panel")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S4.2: a directory specifier resolves", tostring(model and model.reason))
  if model and model.definition then
    eq(model.definition.file, target, "S4.2: ./panel resolves to panel/index.tsx")
    eq(declared_of(model), "open?:boolean", "S4.2: the index file declares the props")
  end
  close_panel()
end

do
  -- S4.2 · an aliased import: the site says B, the file declares Tag
  local target = write_fixture("tag.tsx", {
    "interface TagProps { label: string }",
    "export function Tag(props: TagProps) { return null }",
  })
  local buf = site("alias.tsx", {
    'import { Tag as T } from "./tag"',
    'export const A = () => <T label="x" />',
  }, "<T ")
  local model = at_cursor(buf)
  ok(model and model.definition ~= nil, "S4.2: an aliased import resolves", tostring(model and model.reason))
  if model and model.definition then
    eq(model.definition.file, target, "S4.2: the alias resolves to the file it names")
    eq(declared_of(model), "label!:string", "S4.2: the declared name behind the alias is matched")
  end
  close_panel()
end

do
  -- S4.2 · a specifier that names no file on disk
  local buf = site("missing.tsx", {
    'import { Ghost } from "./ghost"',
    "export const A = () => <Ghost />",
  }, "<Ghost")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4.2: a specifier that resolves to no file still yields usage")
  if model then
    ok(model.definition == nil, "S4.2: no definition is invented when the file is missing")
    eq(declared_of(model), "", "S4.2: no props are invented when the file is missing")
    ok(
      type(model.reason) == "string" and model.reason:find('import "./ghost"', 1, true) ~= nil,
      "S4.2: the reason names the specifier that resolved to no file",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.2 · a path alias is stage 3's job, and the panel says so
  local buf = site("aliaspath.tsx", {
    'import { Btn } from "@/components/Btn"',
    "export const A = () => <Btn />",
  }, "<Btn")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4.2: a non-relative import still yields usage")
  if model then
    ok(model.definition == nil, "S4.2: a non-relative specifier is not resolved here")
    ok(
      type(model.reason) == "string"
        and model.reason:find("@/components/Btn", 1, true) ~= nil
        and model.reason:find("LSP", 1, true) ~= nil,
      "S4.2: the reason names the specifier and says aliases need the LSP stage",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.2 · the component is there, but its props type comes from a third file
  write_fixture("card-types.ts", { "export interface CardProps { title: string }" })
  write_fixture("panel-card.tsx", {
    'import type { CardProps } from "./card-types"',
    "",
    "export function Card({ title }: CardProps) {",
    "  return null",
    "}",
  })
  local buf = site("third.tsx", {
    'import { Card } from "./panel-card"',
    'export const A = () => <Card title="hi" />',
  }, "<Card")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4.2: a props type declared in a third file still yields usage")
  if model then
    ok(
      model.definition == nil,
      "S4.2: a props type imported from a third file is not chased",
      tostring(model.definition)
    )
    eq(declared_of(model), "", "S4.2: no props are invented from the destructuring in that case")
    eq(types_of(model), "title:string/inferred", "S4.2: every prop type falls back to inference")
    ok(
      type(model.reason) == "string"
        and model.reason:find("CardProps", 1, true) ~= nil
        and model.reason:find("panel-card.tsx", 1, true) ~= nil,
      "S4.2: the reason says the type is not declared in the file it found",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.1 · the buffer wins, and its header keeps its exact wording
  local buf = setup(DEFINITION_SRC)
  at(buf, "<Button")
  local model = at_cursor(buf)
  local definition = model and model.definition
  ok(definition ~= nil, "S4.1: a same-buffer definition still resolves first")
  if definition then
    eq(definition.origin, "buffer", "S4.1: the definition says it came from this buffer")
    local declared_line
    for _, line in ipairs(mod.render(model)) do
      if line:match("^DECLARED") then
        declared_line = line
      end
    end
    eq(
      declared_line,
      "DECLARED  ButtonProps  ·  function, line 7",
      "S4.1: a same-buffer header keeps its wording and line"
    )
  end
  close_panel()
end

-- ────────────────── S4 stage 3: the LSP definition fallback ──────────────────

-- Written once, because stage 3 lands on a component in one check and on the
-- props interface in the next; both must describe the same declaration.
local stage3 = write_fixture("stage3.tsx", {
  "interface FancyProps {",
  "  tone?: string",
  "  label: string",
  "}",
  "",
  "export function Fancy({ label }: FancyProps) {",
  "  return null",
  "}",
})

do
  -- S4.3 · the reply points at the component declaration itself
  local buf = site("lsp-component.tsx", {
    'export const A = () => <Fancy label="hi" tone="warm" />',
  }, "<Fancy")
  local model = with_lsp_seam(function()
    return stage3, 6, 16
  end, function()
    return at_cursor(buf)
  end)
  local definition = model and model.definition
  ok(definition ~= nil, "S4.3: the definition the LSP points at resolves", tostring(model and model.reason))
  if definition then
    eq(definition.origin, "lsp", "S4.3: the definition says it came from the LSP")
    eq(definition.file, stage3, "S4.3: the definition carries the absolute path of the LSP target")
    eq(definition.kind, "function", "S4.3: the kind of the declaration at that position")
    eq(declared_of(model), "tone?:string label!:string", "S4.3: the declared props come from that file")
    eq(types_of(model), "label:string/declared tone:string/declared", "S4.3: the usage is typed by the declaration")
    local out = table.concat(mod.render(model), "\n")
    ok(out:find("stage3.tsx:6", 1, true) ~= nil, "S4.3: the DECLARED header names the LSP target and line", out)
    ok(out:find("FancyProps", 1, true) ~= nil, "S4.3: the header keeps the props type name", out)
  end
  close_panel()
end

do
  -- S4.3 · the reply points at the props interface instead of the component
  local buf = site("lsp-interface.tsx", {
    'export const A = () => <Fancy label="hi" />',
  }, "<Fancy")
  local model = with_lsp_seam(function()
    return stage3, 1, 10
  end, function()
    return at_cursor(buf)
  end)
  local definition = model and model.definition
  ok(definition ~= nil, "S4.3: an interface at the target position resolves", tostring(model and model.reason))
  if definition then
    eq(definition.origin, "lsp", "S4.3: an interface target still reports the LSP origin")
    eq(definition.kind, "interface", "S4.3: the declaration at that position is an interface")
    eq(declared_of(model), "tone?:string label!:string", "S4.3: the interface's property signatures are the props")
    local out = table.concat(mod.render(model), "\n")
    ok(out:find("stage3.tsx:1", 1, true) ~= nil, "S4.3: the header names the interface line", out)
  end
  close_panel()
end

do
  -- S4.3 · no LSP client: the real seam, and the panel says so
  local buf = site("lsp-noclient.tsx", {
    'import { Btn } from "@/components/Btn"',
    "export const A = () => <Btn />",
  }, "<Btn")
  local model = at_cursor(buf)
  ok(model ~= nil, "S4.3: usage still works when no LSP client is attached")
  if model then
    ok(model.definition == nil, "S4.3: no definition is invented without an LSP client")
    eq(declared_of(model), "", "S4.3: no props are invented without an LSP client")
    ok(
      type(model.reason) == "string" and model.reason:find("no LSP client is attached", 1, true) ~= nil,
      "S4.3: the reason names the LSP that could not be asked",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.3 · the LSP answered, but with nothing
  local buf = site("lsp-nothing.tsx", {
    'import { Btn } from "@/components/Btn"',
    "export const A = () => <Btn />",
  }, "<Btn")
  local model = with_lsp_seam(function()
    return nil, nil, nil, "the LSP returned no definition"
  end, function()
    return at_cursor(buf)
  end)
  ok(model ~= nil, "S4.3: an empty LSP answer still yields usage")
  if model then
    ok(model.definition == nil, "S4.3: an empty LSP answer yields no definition")
    eq(declared_of(model), "", "S4.3: an empty LSP answer yields no props")
    ok(
      type(model.reason) == "string" and model.reason:find("the LSP returned no definition", 1, true) ~= nil,
      "S4.3: the reason says the LSP returned nothing",
      tostring(model.reason)
    )
  end
  close_panel()
end

do
  -- S4.3 · the real seam against an in-process server: the request carries the
  -- cursor's line and a UTF-16 character offset, and the reply is read back
  local target = write_fixture("lsp-target.tsx", {
    "interface ServerProps { label: string }",
    "export function Server(props: ServerProps) { return null }",
  })
  local seen
  local buf = site("lsp-real.tsx", {
    'export const A = () => <Server label="hi" />',
  }, "<Server")
  local function cmd_fn(dispatchers)
    local closing, request_id = false, 0
    local srv = {}
    function srv.request(method, params, callback)
      if method == "initialize" then
        callback(nil, { capabilities = { definitionProvider = true } })
      elseif method == "shutdown" then
        closing = true
        callback(nil, nil)
      elseif method == "textDocument/definition" then
        seen = params
        callback(nil, { {
          uri = vim.uri_from_fname(target),
          range = { start = { line = 1, character = 16 }, ["end"] = { line = 1, character = 22 } },
        } })
      end
      request_id = request_id + 1
      return true, request_id
    end
    function srv.notify(method)
      if method == "exit" then
        dispatchers.on_exit(0, 15)
      end
    end
    function srv.is_closing()
      return closing
    end
    function srv.terminate()
      closing = true
    end
    return srv
  end
  local client_id = vim.lsp.start({ name = "react-props-spec", cmd = cmd_fn, root_dir = scratch }, { attach = true })
  local client = vim.lsp.get_client_by_id(client_id)
  vim.wait(2000, function()
    return client ~= nil and client.initialized
  end, 10)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local model = at_cursor(buf)
  local definition = model and model.definition
  ok(definition ~= nil, "S4.3: a real LSP reply resolves the definition", tostring(model and model.reason))
  eq(seen and seen.position.line, cursor[1] - 1, "S4.3: the request carries the cursor's 0-indexed line")
  eq(seen and seen.position.character, cursor[2], "S4.3: the request carries the cursor's character offset")
  if definition then
    eq(definition.origin, "lsp", "S4.3: a real LSP reply reports the LSP origin")
    eq(definition.file, target, "S4.3: the reply's URI becomes the target path")
    eq(declared_of(model), "label!:string", "S4.3: the declaration behind the URI declares the props")
    local out = table.concat(mod.render(model), "\n")
    ok(out:find("lsp-target.tsx:2", 1, true) ~= nil, "S4.3: the header names the file the LSP answered with", out)
  end
  close_panel()
end

-- ──────────── S6: opening the file the definition lives in ────────────

do
  -- S6 · stage 3 resolved it elsewhere: open that file and land on the line
  local buf = site("lsp-goto.tsx", {
    'export const A = () => <Fancy label="hi" />',
  }, "<Fancy")
  pcall(vim.cmd, "runtime plugin/react_props.lua")
  with_lsp_seam(function()
    return stage3, 6, 16
  end, function()
    vim.cmd("ReactPropsGoto")
  end)
  eq(vim.api.nvim_buf_get_name(0), stage3, "S6: :ReactPropsGoto opens the file the definition lives in")
  eq(vim.api.nvim_win_get_cursor(0)[1], 6, "S6: and lands on the definition line")
  close_panel()
end

-- ─────────────────────────────── report ───────────────────────────────

if #failures > 0 then
  cleanup()
  for _, f in ipairs(failures) do
    print("✗ " .. f)
  end
  print(("\n%d/%d checks failed"):format(#failures, total))
  os.exit(1)
end

cleanup()
print(("all %d checks passed"):format(total))
os.exit(0)
