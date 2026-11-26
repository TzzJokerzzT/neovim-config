-- react_props: floating panel with the props of the React component under the cursor.
--
-- Parses the jsx/tsx node under the cursor with vim.treesitter and shows two
-- things (S2):
--
--   USAGE     every prop passed at the JSX site, with its source text
--   DECLARED  the prop signature of the component, contrasted against what the
--             site passes
--
-- Resolution follows S4: the component declared in this buffer first, then the
-- file a relative import in this buffer names (parsed with tree-sitter), then
-- the LSP `textDocument/definition` request, which is the only stage that
-- understands path aliases and re-exports. Each miss degrades to the next
-- stage, and the panel says why the last one failed (S5) instead of inventing
-- a signature. From stage 2 on one other file is read, never two.
--
-- LSP access goes through the single seam `M._lsp_definition`: one function to
-- stub, one place that knows the shape of a sync LSP request.
--
-- API:
--   require("lib.react_props").collect(bufnr?, row?, col?) -> model, reason
--     row 0-indexed line, col 0-indexed byte column; both default to the cursor
--     model.component   "Button"
--     model.path        buffer path, relative to the cwd when it can be
--     model.props       { { name, value, type, type_source, kind }
--                       | { kind = "spread", spread, type, type_source } }
--     model.definition  { kind, line, type_name, type_source, origin, file,
--                         display_path, declared = { { name, type, optional } } }
--                       origin is "buffer", "import" or "lsp"; file is the
--                       absolute path of the file that declares it
--     model.reason      why `definition` is nil, or why nothing is declared
--
--   require("lib.react_props")._lsp_definition(bufnr, row, col)
--     -> path, line, byte_col | nil, reason
--     the stage 3 seam: the only function that talks to the LSP, so a test can
--     stub one named entry point instead of the internals around it
--
--   require("lib.react_props").render(model, reason) -> string[]  panel body
--   require("lib.react_props").toggle(opts)                      open or close
--   require("lib.react_props").goto_definition() -> moved, reason
--   require("lib.react_props").open(lines) -> winid
--   require("lib.react_props").close() -> boolean

local M = {}

local NS = vim.api.nvim_create_namespace("react_props")

-- nvim filetype -> the tree-sitter language that can parse it as JSX.
local FT_LANG = {
  javascriptreact = "javascript",
  typescriptreact = "tsx",
  javascript = "javascript",
  typescript = "typescript",
}

-- file extension -> the tree-sitter language that can parse that file. The
-- javascript grammar understands JSX; the typescript grammar does not, so a
-- plain `.ts` file may not contain JSX and only `.tsx` gets the tsx grammar.
local EXT_LANG = {
  tsx = "tsx",
  ts = "typescript",
  jsx = "javascript",
  js = "javascript",
}

-- What a relative import may name, in the order stage 2 probes it (S4).
local IMPORT_SUFFIXES = { ".tsx", ".ts", ".jsx", ".js", "/index.tsx", "/index.ts", "/index.jsx", "/index.js" }

local state = { win = nil, buf = nil }

-- ─────────────────────────────── tree helpers ───────────────────────────────

--- Text of a node in its source: a buffer number or a source string, both of
--- which vim.treesitter.get_node_text understands. Stage 2 parses another file
--- from a string, so every extraction helper below takes a source, not a bufnr.
local function text(node, source)
  return vim.treesitter.get_node_text(node, source)
end

--- Depth-first visit of every named node. `fn` returning false stops the walk.
local function walk(root, fn)
  local stack = { root }
  while #stack > 0 do
    local node = table.remove(stack)
    if fn(node) == false then
      return
    end
    for i = node:named_child_count() - 1, 0, -1 do
      stack[#stack + 1] = node:named_child(i)
    end
  end
end

--- The parser for a buffer, or nil plus the reason it cannot be parsed as JSX.
local function parser_for(bufnr)
  local ft = vim.bo[bufnr].filetype
  local lang = FT_LANG[ft]
  if not lang then
    return nil, ("no JSX parser for filetype '%s'"):format(ft == "" and "none" or ft)
  end
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, lang)
  if not ok or not parser then
    return nil, ("no tree-sitter parser available for '%s'"):format(lang)
  end
  return parser
end

--- The JSX element under `row`/`col`, ascending from the smallest enclosing node.
--- Returns the node holding the attributes and its kind.
local function jsx_element_at(root, row, col)
  local node = root:named_descendant_for_range(row, col, row, col)
  while node do
    local kind = node:type()
    if kind == "jsx_self_closing_element" then
      return node, "self-closing"
    elseif kind == "jsx_opening_element" then
      return node, "element"
    elseif kind == "jsx_element" then
      local open_tag = node:field("open_tag")[1]
      if open_tag then
        return open_tag, "element"
      end
    end
    node = node:parent()
  end
end

-- ──────────────────────────────── extraction ────────────────────────────────

--- A path short enough to read in a panel header: relative to the cwd, `~`
--- outside it.
local function shorten_path(name)
  local cwd = vim.fn.getcwd() .. "/"
  if name:sub(1, #cwd) == cwd then
    return name:sub(#cwd + 1)
  end
  local home = (vim.env.HOME or "") .. "/"
  if #home > 1 and name:sub(1, #home) == home then
    return "~" .. name:sub(#home)
  end
  return name
end

--- Path of the buffer, short enough to read in a panel header.
local function display_path(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return "[No Name]"
  end
  return shorten_path(name)
end

--- The type a value carries by itself, used when nothing is declared for it.
local function infer_type(value)
  if value == nil then
    return "boolean" -- a bare attribute in JSX means true
  end
  local v = vim.trim(value)
  if v == "" then
    return "unknown"
  end
  local first = v:sub(1, 1)
  if first == '"' or first == "'" or first == "`" then
    return "string"
  end
  if v:match("^%-?%d+%.?%d*$") or v:match("^0[xX]%x+$") then
    return "number"
  end
  if v == "true" or v == "false" then
    return "boolean"
  end
  if v == "null" or v == "undefined" then
    return "null"
  end
  if v:match("^%(") or v:match("^function") or v:find("=>", 1, true) then
    return "function"
  end
  if v:match("^[%{%[]") then
    return v:sub(1, 1) == "{" and "object" or "array"
  end
  if v:match("^<") then
    return "element"
  end
  return "unknown"
end

--- Strip the braces of a jsx_expression: `{go}` -> `go`.
local function expression_body(node, source)
  return (text(node, source):gsub("^{%s*", ""):gsub("%s*}$", ""))
end

--- The props passed at the JSX site, in source order.
local function usage_props(element, source)
  local props = {}
  for child in element:iter_children() do
    local kind = child:type()
    if kind == "jsx_attribute" then
      local name_node, value_node
      for sub in child:iter_children() do
        if not sub:named() then
          -- skip `=`, `?` and other anonymous tokens
        elseif not name_node then
          name_node = sub
        else
          value_node = value_node or sub
        end
      end
      if name_node then
        local value
        if value_node then
          if value_node:type() == "jsx_expression" then
            value = expression_body(value_node, source)
          else
            value = text(value_node, source)
          end
        end
        props[#props + 1] = { name = text(name_node, source), value = value, kind = "attribute" }
      end
    elseif kind == "jsx_expression" then
      -- a spread: `{...rest}` has no jsx_attribute wrapper
      local body = expression_body(child, source)
      local spread = body:match("^%.%.%.(.*)$")
      if spread then
        props[#props + 1] = { kind = "spread", spread = vim.trim(spread) }
      end
    end
  end
  return props
end

--- Names bound by a destructuring pattern: `{ a, b = 1, c: alias, ...rest }`.
local function pattern_names(pattern, source)
  local names = {}
  if not pattern then
    return names
  end
  for child in pattern:iter_children() do
    local kind = child:type()
    if kind == "shorthand_property_identifier_pattern" then
      names[#names + 1] = text(child, source)
    elseif kind == "object_assignment_pattern" then
      local left = child:field("left")[1]
      if left then
        names[#names + 1] = text(left, source)
      end
    elseif kind == "pair_pattern" then
      local key = child:field("key")[1]
      if key then
        names[#names + 1] = text(key, source)
      end
    end
  end
  return names
end

--- The last type name in a list of type arguments.
--- `React.FC<Props>` and `forwardRef<Ref, Props>` both put the props type last.
local function last_type_argument(args, source)
  if not args then
    return nil
  end
  local last
  for arg in args:iter_children() do
    local kind = arg:type()
    if kind == "type_identifier" or kind == "nested_type_identifier" then
      last = text(arg, source)
    end
  end
  return last
end

--- What a type node points at: a named type, or an inline object type.
---@return table|nil { kind = "named", name = string } | { kind = "inline", node = object_type }
local function type_target(node, source)
  if not node then
    return nil
  end
  local kind = node:type()
  if kind == "type_identifier" or kind == "nested_type_identifier" then
    return { kind = "named", name = text(node, source) }
  elseif kind == "object_type" then
    -- an inline signature is its own declaration, with no name to look up
    return { kind = "inline", node = node }
  elseif kind == "generic_type" then
    local name = last_type_argument(node:field("type_arguments")[1], source)
    if name then
      return { kind = "named", name = name }
    end
  end
  return nil
end

--- The target of a type_annotation wrapper (`: Props`) or of a bare type node.
local function annotation_target(annotation, source)
  if not annotation then
    return nil
  end
  if annotation:type() ~= "type_annotation" then
    return type_target(annotation, source)
  end
  for child in annotation:iter_children() do
    if child:named() then
      return type_target(child, source)
    end
  end
  return nil
end

--- Declared props of one property_signature: name, type text, optionality.
local function declared_from_signature(signature, source)
  local out = {}
  for child in signature:iter_children() do
    local kind = child:type()
    if kind == "property_signature" then
      local name_node = child:field("name")[1]
      if name_node then
        local name = text(name_node, source)
        local annotation = child:field("type")[1]
        local raw = text(child, source)
        local before_colon = raw:match("^([^:]*)") or ""
        out[#out + 1] = {
          name = name,
          -- `: string` -> `string`, keeping union and function types readable
          type = annotation and vim.trim((text(annotation, source):gsub("^:%s*", ""))) or nil,
          optional = before_colon:find("?", 1, true) ~= nil,
        }
      end
    end
  end
  return out
end

--- The interface_body / object_type node of a props type declared in `root`.
local function find_props_type(root, type_name, source)
  local body
  walk(root, function(node)
    local kind = node:type()
    if kind == "interface_declaration" or kind == "type_alias_declaration" then
      local name_node = node:field("name")[1]
      if name_node and text(name_node, source) == type_name then
        body = node:field("body")[1] or node:field("value")[1]
        if body then
          return false
        end
      end
    end
    return true
  end)
  return body
end

--- The component a `forwardRef` / `memo` call wraps, plus the call's type arguments.
--- Both are transparent wrappers: the component inside still declares the props.
local function unwrap_wrapper(call, source)
  local fn = call:field("function")[1]
  if not fn then
    return nil
  end
  -- match the last segment so `React.forwardRef` counts as `forwardRef`
  local name = text(fn, source):match("([%w_$]+)$")
  if name ~= "forwardRef" and name ~= "memo" then
    return nil
  end
  local args = call:field("arguments")[1]
  if not args then
    return nil
  end
  local inner
  walk(args, function(node)
    local kind = node:type()
    if kind == "arrow_function" or kind == "function_expression" then
      inner = node
      return false
    end
    return true
  end)
  if not inner then
    return nil
  end
  return inner, call:field("type_arguments")[1]
end

--- The component declaration named `component` in `root`, if any.
local function find_definition(root, component, source)
  local short = component:match("([%w_$]+)$") or component
  local found
  walk(root, function(node)
    local kind = node:type()
    local name_node, params, declarator_type

    if kind == "function_declaration" then
      name_node = node:field("name")[1]
      params = node:field("parameters")[1]
      if name_node and text(name_node, source) == short then
        found = { kind = "function", node = node, params = params, line = node:start() + 1 }
        return false
      end
    elseif kind == "variable_declarator" then
      name_node = node:field("name")[1]
      local value = node:field("value")[1]
      declarator_type = node:field("type")[1]
      if name_node and value and text(name_node, source) == short then
        local component, type_arguments = value, nil
        if value:type() == "call_expression" then
          component, type_arguments = unwrap_wrapper(value, source)
        end
        local value_kind = component and component:type()
        if value_kind == "arrow_function" or value_kind == "function_expression" then
          found = {
            kind = value_kind == "arrow_function" and "arrow" or "function",
            node = node,
            params = component:field("parameters")[1],
            annotation = declarator_type,
            type_arguments = type_arguments,
            line = node:start() + 1,
          }
          return false
        end
      end
    elseif kind == "class_declaration" then
      name_node = node:field("name")[1]
      if name_node and text(name_node, source) == short then
        found = { kind = "class", node = node, declared = {}, line = node:start() + 1 }
        return false
      end
    end
    return true
  end)
  return found
end

--- The component of a `export default (props: Props) => ...`, when the name the
--- import binds says nothing about how the module declares it.
--- Only `export default` counts: `export const X = ...` has a name to match.
local function find_default_export(root, source)
  local found
  walk(root, function(node)
    if node:type() ~= "export_statement" then
      return true
    end
    local is_default = false
    for child in node:iter_children() do
      if not child:named() and text(child, source) == "default" then
        is_default = true
      end
    end
    if not is_default then
      return true
    end
    for child in node:iter_children() do
      local kind = child:type()
      if kind == "arrow_function" or kind == "function_expression" then
        found = {
          kind = kind == "arrow_function" and "arrow" or "function",
          node = child,
          params = child:field("parameters")[1],
          line = child:start() + 1,
        }
        return false
      end
    end
    return true
  end)
  return found
end

--- Resolve the definition's prop signature and its declared props.
local function describe_definition(root, definition, source)
  if definition.kind == "class" then
    return definition
  end

  -- The signature can sit on the parameter (`(p: Props)`, `({a}: {a: string})`),
  -- on the declarator (`const B: React.FC<Props> = ...`) or in the wrapper's
  -- type arguments (`forwardRef<Ref, Props>`), in that order of precedence.
  local target
  local names = {}
  local params = definition.params
  if params then
    for param in params:iter_children() do
      local kind = param:type()
      if kind == "required_parameter" or kind == "optional_parameter" then
        local pattern = param:field("pattern")[1]
        target = annotation_target(param:field("type")[1], source)
        -- only destructuring names props: a bare identifier is the whole props
        -- object, so calling it a prop would invent a `props` prop
        if pattern and pattern:type() == "object_pattern" then
          vim.list_extend(names, pattern_names(pattern, source))
        end
        break
      elseif kind == "identifier" then
        break
      end
    end
  end
  target = target or annotation_target(definition.annotation, source)
  if not target and definition.type_arguments then
    local name = last_type_argument(definition.type_arguments, source)
    if name then
      target = { kind = "named", name = name }
    end
  end

  local type_name
  local declared = {}
  if target and target.kind == "inline" then
    -- an inline object type is a complete signature and has no name
    declared = declared_from_signature(target.node, source)
  elseif target then
    type_name = target.name
    local body = find_props_type(root, type_name, source)
    if body then
      declared = declared_from_signature(body, source)
    else
      -- the type is named but declared in another file: say so instead of
      -- reading that one too and calling its props ours (S4 reads one file)
      definition.type_missing = true
    end
  end

  -- Untyped destructuring still tells us the prop names.
  if #declared == 0 and #names > 0 then
    for _, name in ipairs(names) do
      declared[#declared + 1] = { name = name, type = nil, optional = false }
    end
  end

  -- Where the signature came from, so the panel can label it honestly: a named
  -- type, an inline type literal, or just the destructuring pattern.
  local type_source
  if target and target.kind == "inline" then
    type_source = "inline"
  elseif type_name then
    type_source = "named"
  elseif #declared > 0 then
    type_source = "destructured"
  end

  definition.type_name = type_name
  definition.type_source = type_source
  definition.declared = declared
  return definition
end

-- ──────────────────────── stage 2: a relative import ────────────────────────

--- The names one import_clause brings into scope, each with the import kind.
--- `import { Btn as B }` binds the local name `B` for the declared name `Btn`.
local function import_bindings(clause, source)
  local bindings = {}
  for child in clause:iter_children() do
    local kind = child:type()
    if kind == "identifier" then
      bindings[#bindings + 1] = { kind = "default", local_name = text(child, source) }
    elseif kind == "namespace_import" then
      for sub in child:iter_children() do
        if sub:type() == "identifier" then
          bindings[#bindings + 1] = { kind = "namespace", local_name = text(sub, source) }
        end
      end
    elseif kind == "named_imports" then
      for spec in child:iter_children() do
        if spec:type() == "import_specifier" then
          local name = spec:field("name")[1]
          local alias = spec:field("alias")[1]
          if name then
            bindings[#bindings + 1] = {
              kind = "named",
              local_name = text(alias or name, source),
              imported = text(name, source),
            }
          end
        end
      end
    end
  end
  return bindings
end

--- The import that brings `component` into scope, if any.
--- Matches the last identifier segment of the site (`<UI.Btn />` -> `Btn`) and
--- the local name the import binds, so `import { Btn as B }` matches `<B />`.
--- An `import type { Props }` brings a type, never a component: it cannot be
--- the runtime value the JSX site renders, so it is not a match.
local function find_import(root, component, source)
  local head = component:match("^([%w_$]+)")
  local short = component:match("([%w_$]+)$") or component
  local found
  walk(root, function(node)
    if node:type() ~= "import_statement" then
      return true
    end
    local specifier_node, clause
    local type_only = false
    for child in node:iter_children() do
      local kind = child:type()
      if kind == "type" then
        type_only = true
      elseif kind == "import_clause" then
        clause = child
      elseif kind == "string" then
        specifier_node = child
      end
    end
    if type_only or not clause or not specifier_node then
      return true
    end
    for _, binding in ipairs(import_bindings(clause, source)) do
      local matches
      if binding.kind == "namespace" then
        -- `import * as UI` is used as `UI.Btn`: the namespace is the head
        matches = component:find(".", 1, true) ~= nil and head == binding.local_name
      else
        matches = short == binding.local_name
      end
      if matches then
        local raw = text(specifier_node, source)
        found = {
          kind = binding.kind,
          local_name = binding.local_name,
          imported = binding.imported,
          -- the quotes are the string literal's, not the module's path
          specifier = raw:match('^"(.*)"$') or raw:match("^'(.*)'$") or raw,
        }
        return false
      end
    end
    return true
  end)
  return found
end

--- The candidates a relative specifier may name, in the order S4 probes them.
--- A specifier that already carries an extension is taken literally first: S4
--- lists the extensionless forms, and `./btn.tsx` names `btn.tsx`, not
--- `btn.tsx.tsx`.
local function import_candidates(dir, specifier)
  local base = vim.fs.normalize(dir .. "/" .. specifier)
  local out = {}
  if base:match("%.%a+$") then
    out[1] = base
  end
  for _, suffix in ipairs(IMPORT_SUFFIXES) do
    out[#out + 1] = base .. suffix
  end
  return out
end

--- The first candidate that exists as a file, or nil.
local function existing_file(dir, specifier)
  for _, candidate in ipairs(import_candidates(dir, specifier)) do
    local stat = vim.uv.fs_stat(candidate)
    if stat and stat.type == "file" then
      return candidate
    end
  end
  return nil
end

--- Read a file and parse it with the grammar its extension needs.
---@return table|nil root, string|nil source_text, string|nil lang
local function parse_file(file)
  local lang = EXT_LANG[file:match("%.(%w+)$") or ""]
  if not lang then
    return nil, nil, nil, ("no tree-sitter parser for %s"):format(file)
  end
  local read_ok, lines = pcall(vim.fn.readfile, file)
  if not read_ok then
    return nil, nil, nil, ("%s could not be read"):format(file)
  end
  local src = table.concat(lines, "\n")
  local parser_ok, parser = pcall(vim.treesitter.get_string_parser, src, lang)
  if not parser_ok or not parser then
    return nil, nil, nil, ("no tree-sitter parser available for '%s'"):format(lang)
  end
  local tree_ok, trees = pcall(function()
    return parser:parse()
  end)
  if not tree_ok or not trees or not trees[1] then
    return nil, nil, nil, ("%s could not be parsed as %s"):format(file, lang)
  end
  return trees[1]:root(), src, lang
end

--- Stage 2 of the resolution order (S4): the component declared in the file a
--- relative import in this buffer names. Exactly one file is read: no
--- recursion, no barrels, no path aliases.
---@return table|nil target { root, source, definition, file, display }
---@return string|nil reason why this stage missed
local function resolve_imported_definition(root, component, bufnr)
  local import = find_import(root, component, bufnr)
  if not import then
    return nil, ("%s is not defined in this buffer and no import brings it in"):format(component)
  end
  if import.specifier:sub(1, 1) ~= "." then
    -- path aliases (`@/components/Btn`) and packages need the module resolution
    -- only the LSP stage understands (T11)
    return nil, ('the import "%s" is not a relative path: path aliases need the LSP stage'):format(
      import.specifier
    )
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  if bufname == "" then
    return nil, ('the relative import "%s" cannot be resolved: this buffer has no name'):format(import.specifier)
  end
  local file = existing_file(vim.fn.fnamemodify(bufname, ":h"), import.specifier)
  if not file then
    return nil, ('the import "%s" resolves to no file (tried .tsx, .ts, .jsx, .js and their /index variant)'):format(
      import.specifier
    )
  end
  local target_root, src = parse_file(file)
  if not target_root then
    return nil, ("%s could not be parsed as a component module"):format(shorten_path(file))
  end

  -- The declaration to look for: the name the site uses first, then the name
  -- the import renames (`import { Btn as B }` still declares `Btn`).
  local names = {}
  if import.kind == "namespace" then
    names[1] = component:match("([%w_$]+)$") or component
  else
    names[1] = import.local_name
    if import.imported and import.imported ~= import.local_name then
      names[#names + 1] = import.imported
    end
  end
  local definition
  for _, name in ipairs(names) do
    definition = find_definition(target_root, name, src)
    if definition then
      break
    end
  end
  if not definition and import.kind ~= "named" then
    definition = find_default_export(target_root, src)
  end
  local display = shorten_path(file)
  if not definition then
    return nil, ("%s is not declared in %s"):format(component, display)
  end
  return {
    root = target_root,
    source = src,
    definition = definition,
    file = file,
    display = display,
  }
end

-- ────────────────────────────── stage 3: the LSP ──────────────────────────────

--- The declaration a position in `root` lands on: a component, or a props
--- `interface` / `type`. A component is looked up with `find_definition` so the
--- shape stays the one `describe_definition` expects (params, declarator
--- annotation, wrapper type arguments).
local function declaration_at(root, row, col, source)
  local node = root:named_descendant_for_range(row, col, row, col)
  while node do
    local kind = node:type()
    if kind == "interface_declaration" or kind == "type_alias_declaration" then
      local name_node = node:field("name")[1]
      local body = node:field("body")[1] or node:field("value")[1]
      if name_node and body then
        -- an interface or a type alias IS the signature: its property_signature
        -- children are the declared props, with no component to describe
        return {
          kind = kind == "interface_declaration" and "interface" or "type",
          node = node,
          line = node:start() + 1,
          type_name = text(name_node, source),
          type_source = "named",
          declared = declared_from_signature(body, source),
        }
      end
    elseif kind == "function_declaration" or kind == "variable_declarator" or kind == "class_declaration" then
      local name_node = node:field("name")[1]
      local name = name_node and text(name_node, source)
      local found = name and find_definition(root, name, source)
      if found then
        return found
      end
    end
    node = node:parent()
  end
end

--- Turn one entry of a definition result into a URI and a range.
--- Servers answer with a Location, a LocationLink or a list of either, so the
--- shape is discovered instead of assumed; nil means "nothing usable here".
local function location_of(entry)
  if type(entry) ~= "table" then
    return nil
  end
  if entry.uri and entry.range then
    return entry.uri, entry.range
  end
  if entry.targetUri and (entry.targetSelectionRange or entry.targetRange) then
    return entry.targetUri, entry.targetSelectionRange or entry.targetRange
  end
  for _, item in ipairs(entry) do
    local uri, range = location_of(item)
    if uri then
      return uri, range
    end
  end
end

--- Stage 3 of the resolution order (S4): the `textDocument/definition` request.
--- This is the single seam between the panel and the LSP, kept in one function
--- so the resolution logic above does not depend on how nvim spells a sync LSP
--- request, and so a test can stub exactly one entry point.
---@return string|nil path absolute path of the file the definition lives in
---@return integer|nil line 1-indexed line of the definition
---@return integer|nil byte_col 0-indexed byte column of the definition in that line
---@return string|nil reason why this stage missed
function M._lsp_definition(bufnr, row, col)
  if vim.api.nvim_buf_get_name(bufnr) == "" then
    -- the request is addressed by URI, and an unnamed buffer has none
    return nil, nil, nil, "this buffer has no name, so no definition request could be made"
  end
  local client = vim.lsp.get_clients({ bufnr = bufnr })[1]
  if not client then
    return nil, nil, nil, "no LSP client is attached to this buffer, so no definition request was made"
  end

  -- `vim.lsp.buf_request_sync` still exists in this build, but the per-client
  -- `client:request_sync` is the form nvim 0.12 uses internally: it returns the
  -- raw result for one client and needs no global handler. The protocol
  -- position is a character offset in the client's own encoding, not a byte
  -- column, so the cursor column is converted rather than passed along.
  local line_text = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local params = {
    textDocument = { uri = vim.uri_from_bufnr(bufnr) },
    position = { line = row, character = vim.str_utfindex(line_text, client.offset_encoding, col, false) },
  }
  local asked, response = pcall(function()
    return client:request_sync("textDocument/definition", params, 1000, bufnr)
  end)
  local result = asked and response and not response.err and response.result
  local uri, range = location_of(result)
  if not uri or type(range) ~= "table" or type(range.start) ~= "table" then
    return nil, nil, nil, "the LSP returned no definition"
  end

  local path = vim.uri_to_fname(uri)
  path = path and path ~= "" and path or nil
  if not path or path:match("^%a[%w+.%-]*://") then
    -- virtual documents (`jdt://…`) have no file this feature can read
    return nil, nil, nil, "the LSP returned a location this feature cannot read"
  end

  -- the reply's character offset is in the client's encoding: read the one
  -- line it points at and convert it back to a byte column for tree-sitter
  local read_ok, lines = pcall(vim.fn.readfile, path, "", range.start.line + 1)
  local target_line = read_ok and lines and lines[#lines]
  if not target_line then
    return nil, nil, nil, "the LSP returned a location this feature cannot read"
  end
  local byte_col = vim.str_byteindex(target_line, client.offset_encoding, range.start.character, false)
  return path, range.start.line + 1, byte_col
end

--- Read the file stage 3 named and describe the declaration at that position.
--- One hop only: a props type declared in a third file is reported, never read.
---@return table|nil definition, string|nil reason
local function resolve_lsp_definition(bufnr, row, col)
  local path, line, byte_col, miss = M._lsp_definition(bufnr, row, col)
  if not path then
    return nil, miss or "the LSP returned no definition"
  end
  local display = shorten_path(path)
  local root, source = parse_file(path)
  if not root then
    return nil, ("the LSP returned %s, which this feature cannot read as a component module"):format(display)
  end
  local definition = declaration_at(root, line - 1, byte_col, source)
  if not definition then
    return nil, ("the LSP points at %s:%d, which declares no component or props type this feature can read"):format(
      display,
      line
    )
  end
  if not definition.declared then
    definition = describe_definition(root, definition, source)
  end
  if definition.type_missing then
    return nil, ("the props type %s is not declared in %s: it comes from another file, "
      .. "and only one hop is taken"):format(definition.type_name, display)
  end
  definition.origin = "lsp"
  definition.file = path
  definition.display_path = display
  return definition
end

-- ──────────────────────────────── the model ────────────────────────────────

--- Parse the JSX element at `row`/`col` of `bufnr` into a render model.
---@return table|nil model, string|nil reason
function M.collect(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "buffer is not valid"
  end
  if row == nil or col == nil then
    local cursor = vim.api.nvim_win_get_cursor(0)
    row, col = row or (cursor[1] - 1), col or cursor[2]
  end

  local parser, parser_reason = parser_for(bufnr)
  if not parser then
    return nil, parser_reason
  end

  local ok, tree = pcall(function()
    return parser:parse()[1]
  end)
  if not ok or not tree then
    return nil, "the buffer could not be parsed as JSX"
  end

  local root = tree:root()
  local element, element_kind = jsx_element_at(root, row, col)
  if not element then
    return nil, "cursor is not on a JSX element"
  end

  local name_node = element:field("name")[1]
  if not name_node then
    return nil, "the JSX element under the cursor has no component name"
  end

  local model = {
    component = text(name_node, bufnr),
    kind = element_kind,
    line = element:start() + 1,
    path = display_path(bufnr),
    props = usage_props(element, bufnr),
  }

  -- The resolution order of S4, in order: (1) this buffer, (2) the file a
  -- relative import names, (3) the LSP definition request. A miss degrades to
  -- the next stage and keeps the earlier reason, so the panel can say why the
  -- last stages came up empty.
  local definition = find_definition(root, model.component, bufnr)
  if definition then
    model.definition = describe_definition(root, definition, bufnr)
    model.definition.origin = "buffer"
    model.definition.file = vim.api.nvim_buf_get_name(bufnr)
    model.definition.display_path = model.path
    if #model.definition.declared == 0 then
      model.reason = ("no props signature found for %s in this buffer"):format(model.component)
    end
  else
    local target, import_reason = resolve_imported_definition(root, model.component, bufnr)
    if not target then
      local lsp_definition, lsp_reason = resolve_lsp_definition(bufnr, row, col)
      if not lsp_definition then
        model.reason = import_reason and (import_reason .. "; " .. lsp_reason) or lsp_reason
      else
        model.definition = lsp_definition
        if #lsp_definition.declared == 0 then
          model.reason = ("no props signature found for %s in %s"):format(model.component, lsp_definition.display_path)
        end
      end
    else
      local imported = describe_definition(target.root, target.definition, target.source)
      if imported.type_missing then
        -- naming the props type here is honest, but its props live in a file
        -- stage 2 does not read
        model.reason = ("the props type %s is not declared in %s: it comes from another file, "
          .. "which needs the LSP stage"):format(imported.type_name, target.display)
      else
        imported.origin = "import"
        imported.file = target.file
        imported.display_path = target.display
        model.definition = imported
        if #imported.declared == 0 then
          model.reason = ("no props signature found for %s in %s"):format(model.component, target.display)
        end
      end
    end
  end

  -- Per-prop type: the declared one when the signature resolves it, the type
  -- the value implies otherwise (S2).
  local declared_types = {}
  for _, declared in ipairs((model.definition or {}).declared or {}) do
    if declared.type then
      declared_types[declared.name] = declared.type
    end
  end
  for _, prop in ipairs(model.props) do
    if prop.kind == "spread" then
      prop.type, prop.type_source = "spread", "inferred"
    elseif declared_types[prop.name] then
      prop.type, prop.type_source = declared_types[prop.name], "declared"
    else
      prop.type, prop.type_source = infer_type(prop.value), "inferred"
    end
  end

  return model
end

-- ──────────────────────────────── rendering ────────────────────────────────

local function rule(width)
  return string.rep("─", width)
end

local function padded(s, width)
  return s .. string.rep(" ", math.max(0, width - vim.fn.strdisplaywidth(s)))
end

M.render = function(model, reason)
  if not model then
    return {
      "React Props",
      "",
      reason or "nothing to show under the cursor",
    }
  end

  local lines = {
    ("%s  ·  %s:%d  ·  %s element"):format(model.component, model.path or "[No Name]", model.line, model.kind),
  }

  -- USAGE ───────────────────────────────────────────────────────────────
  local attributes, spreads = 0, 0
  for _, prop in ipairs(model.props or {}) do
    if prop.kind == "spread" then
      spreads = spreads + 1
    else
      attributes = attributes + 1
    end
  end

  local count = ("%d prop%s"):format(attributes, attributes == 1 and "" or "s")
  if spreads > 0 then
    count = count .. (", %d spread%s"):format(spreads, spreads == 1 and "" or "s")
  end
  lines[#lines + 1] = rule(math.min(vim.fn.strdisplaywidth(lines[1]), 78))
  lines[#lines + 1] = "USAGE  (" .. count .. ")"

  -- one shared name column, wide enough for the longest prop at this site
  local name_width = 10
  for _, prop in ipairs(model.props or {}) do
    local label = prop.kind == "spread" and prop.spread or prop.name
    if label then
      name_width = math.max(name_width, vim.fn.strdisplaywidth(label) + 2)
    end
  end

  if #(model.props or {}) == 0 then
    lines[#lines + 1] = "  (no props passed)"
  end
  for _, prop in ipairs(model.props or {}) do
    local typed = "  ·  " .. (prop.type or "unknown")
    if prop.kind == "spread" then
      lines[#lines + 1] = "  {..." .. prop.spread .. "}" .. typed
    elseif prop.value == nil then
      -- no value to show: the name, then its type
      lines[#lines + 1] = "  " .. (padded(prop.name, name_width):gsub("%s+$", "")) .. typed
    else
      lines[#lines + 1] = "  " .. padded(prop.name, name_width) .. prop.value .. typed
    end
  end

  -- DECLARED ────────────────────────────────────────────────────────────
  lines[#lines + 1] = ""
  local definition = model.definition
  if not definition or #(definition.declared or {}) == 0 then
    lines[#lines + 1] = "DECLARED  " .. (model.reason or "no props signature found in this buffer")
    return lines
  end

  local label
  if definition.type_source == "named" then
    label = definition.type_name
  elseif definition.type_source == "inline" then
    label = "inline type"
  else
    label = "destructured params (untyped)"
  end
  if (definition.origin == "import" or definition.origin == "lsp") and definition.display_path then
    -- a signature from another file is only useful with the file it came from
    lines[#lines + 1] = ("DECLARED  %s  ·  %s, %s:%d"):format(
      label,
      definition.kind,
      definition.display_path,
      definition.line
    )
  else
    lines[#lines + 1] = ("DECLARED  %s  ·  %s, line %d"):format(label, definition.kind, definition.line)
  end

  local passed = {}
  for _, prop in ipairs(model.props or {}) do
    if prop.kind ~= "spread" then
      passed[prop.name] = true
    end
  end
  local declared_names = {}
  for _, declared in ipairs(definition.declared) do
    declared_names[declared.name] = true
  end

  local declared_width = 12
  for _, declared in ipairs(definition.declared) do
    declared_width = math.max(declared_width, vim.fn.strdisplaywidth(declared.name) + 2)
  end

  for _, declared in ipairs(definition.declared) do
    local status
    if passed[declared.name] then
      status = "passed"
    elseif spreads > 0 then
      -- a spread could be supplying it: never claim it is missing
      status = "maybe"
    elseif declared.optional then
      -- declared but not passed, and the component does not require it
      status = "absent"
    else
      status = "missing"
    end
    local suffix = declared.type and (": " .. declared.type) or ""
    if declared.optional then
      suffix = suffix .. (suffix == "" and "optional" or "  (optional)")
    end
    lines[#lines + 1] = "  " .. padded(status, 9) .. padded(declared.name, declared_width) .. suffix
  end

  for _, prop in ipairs(model.props or {}) do
    if prop.kind ~= "spread" and not declared_names[prop.name] then
      lines[#lines + 1] = "  " .. padded("extra", 9) .. padded(prop.name, declared_width) .. "(not declared)"
    end
  end

  -- padding is only useful while something follows it
  for i, line in ipairs(lines) do
    lines[i] = (line:gsub("%s+$", ""))
  end

  return lines
end

-- ───────────────────────────── the floating panel ─────────────────────────────

--- Close the panel if it is open. Safe to call at any time.
function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
  state.win, state.buf = nil, nil
  return true
end

--- Open a floating window holding `lines` next to the cursor.
function M.open(lines)
  M.close()

  -- A float taller or wider than the screen is silently clipped by nvim, and
  -- this panel does not take focus, so anything clipped would be unreachable.
  -- Cut it ourselves and say how much was left out.
  local max_height = math.max(3, vim.o.lines - 4)
  if #lines > max_height then
    local hidden = #lines - (max_height - 1)
    local kept = {}
    for i = 1, max_height - 1 do
      kept[i] = lines[i]
    end
    kept[#kept + 1] = ("… +%d more line%s"):format(hidden, hidden == 1 and "" or "s")
    lines = kept
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "react_props"

  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = math.min(math.max(width + 2, 24), math.max(24, vim.o.columns - 2), 100)

  local win = vim.api.nvim_open_win(buf, false, {
    relative = "cursor",
    style = "minimal",
    border = "rounded",
    title = " React Props ",
    title_pos = "center",
    width = width,
    height = #lines,
    row = 1,
    col = 0,
    focusable = false,
  })
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = false
  vim.wo[win].signcolumn = "no"

  -- light highlighting: the header and the block labels
  vim.api.nvim_buf_add_highlight(buf, NS, "Title", 0, 0, -1)
  for i, line in ipairs(lines) do
    if line:match("^USAGE") or line:match("^DECLARED") then
      vim.api.nvim_buf_add_highlight(buf, NS, "Special", i - 1, 0, 7)
    end
  end

  state.win, state.buf = win, buf

  -- a panel is a viewer, not a place to live: leave the buffer and it goes away
  local group = vim.api.nvim_create_augroup("ReactPropsPanel", { clear = true })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = group,
    buffer = vim.api.nvim_get_current_buf(),
    desc = "React Props: close the panel when leaving the buffer",
    callback = function()
      M.close()
    end,
  })

  return win
end

--- Jump to the line where the component under the cursor is defined (S6).
--- A definition in this buffer moves the cursor here; a definition another stage
--- resolved in another file opens that file and lands on the definition line.
--- Nothing is ever forced: unsaved work and an unreadable file are reported.
---@return boolean moved, string|nil reason
function M.goto_definition()
  local model, reason = M.collect()
  if not model then
    reason = reason or "nothing to jump to under the cursor"
    vim.notify("React Props: " .. reason, vim.log.levels.WARN)
    return false, reason
  end
  local definition = model.definition
  if not definition then
    reason = model.reason or ("%s is not defined in this buffer"):format(model.component)
    vim.notify("React Props: " .. reason, vim.log.levels.WARN)
    return false, reason
  end

  local here = vim.api.nvim_buf_get_name(0)
  local file = definition.file
  if definition.origin == "buffer" or not file or file == "" or file == here then
    vim.api.nvim_win_set_cursor(0, { definition.line, 0 })
    vim.cmd("normal! zz")
    return true
  end

  -- `:edit` refuses to abandon unsaved work (E37) and this feature never
  -- force-writes, so ask instead of discarding anything silently.
  local display = definition.display_path or file
  if vim.bo[0].modified then
    reason = ("%s is defined in %s: save this buffer first, it has unsaved changes"):format(
      model.component,
      display
    )
    vim.notify("React Props: " .. reason, vim.log.levels.WARN)
    return false, reason
  end
  local opened, err = pcall(vim.cmd, "edit " .. vim.fn.fnameescape(file))
  if not opened then
    reason = ("%s is defined in %s, which could not be opened: %s"):format(
      model.component,
      display,
      tostring(err)
    )
    vim.notify("React Props: " .. reason, vim.log.levels.WARN)
    return false, reason
  end
  vim.api.nvim_win_set_cursor(0, { definition.line, 0 })
  vim.cmd("normal! zz")
  return true
end

--- Open the panel for the JSX element under the cursor, or close it when open.
function M.toggle()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    M.close()
    return
  end
  local model, reason = M.collect()
  M.open(M.render(model, reason))
end

return M
