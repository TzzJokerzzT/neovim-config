# React Props Viewer — floating panel with the props of the JSX component under the cursor

Local Neovim feature for this config: a floating panel driven by `vim.treesitter`
that reads the `jsx`/`tsx` node under the cursor. No external plugin, no LSP.

## Specs

S1 — Scope of the feature (user, verbatim): "Vamos a construir un Visor de componentes de react. Debe ser un panel flotante que muestre las props de un componente bajo el cursor Tree-sitter(vim.treesitter) para que parsee el jsx/tsx". The panel is a floating window (`nvim_open_win`), the parser is `vim.treesitter`, the input is the JSX/TSX element under the cursor.

S2 — Content, both halves (user option, verbatim): "Ambas: uso + definición" — "Muestra las props pasadas en el sitio y, cuando puede resolver el componente, contrasta contra su interface." So the panel shows (a) every prop passed at the JSX site with the source text of its value, and (b) when the component's definition is resolvable, its declared prop signature, marking which declared props are and are not passed at the site. Each usage row also carries a type: the declared type when the signature is resolved for that prop, the type inferred from the passed value otherwise (user, L5: "Ambos: declarado si existe, inferido si no"). The header carries the buffer path with the line (user, L5: "la ruta del archivo").

S3 — Opening (user option, verbatim): "Keymap explícito" — "Un atajo (ej. <leader>rp) abre/cierra el panel para el componente bajo el cursor. Predecible y sin ruido." One keymap toggles the panel open and closed, plus a `:ReactProps` command. No `CursorHold` autocmd, no automatic panel.

S4 — Resolution order (REWRITTEN at L8/L9; the original "Solo el archivo actual" is superseded):
  1. the component declared in this buffer, always first and never skipped;
  2. the file named by a relative import in this buffer, parsed with
     Tree-sitter: `.tsx`/`.ts`/`.jsx`/`.js` and their `/index` variants, no
     path aliases, no barrels;
  3. the LSP `textDocument/definition` request, the only stage that
     understands aliases, tsconfig paths and re-exports.
Each stage may be unavailable. A miss degrades to the next stage, and the
panel must say which stage produced the signature and why the last one failed.
Reading another file is allowed from stage 2 on; the panel shows that file's
path and `:ReactPropsGoto` opens it.

S5 — Honest output (consequence of S2+S4): when the panel cannot resolve a definition, or the cursor is not on a JSX element, it says so in its own body instead of showing nothing or an empty frame. Never invent props.

S6 — Navigation (user, L5): "tambien la ruta del archivo y podamos ir al archivo", resolved as "Saltar a la definición en este buffer" and "Otro keymap en el buffer fuente". A second keymap and a `:ReactPropsGoto` command move the cursor to the line where the component is defined. When the definition is in this buffer the cursor moves here; when S4 resolved it in another file, that file is opened and the cursor placed on the definition line. When no stage resolves it, the cursor does not move and the reason is reported.

## Tasks

- [x] T1 — Extractor: JSX element + props at cursor → structured data (S1, S2)
- [x] T2 — Same-buffer definition resolution + usage×definition contrast (S2, S4, S5)
- [x] T3 — Floating panel, `:ReactProps` command, toggle keymap (S1, S3)
- [x] T4 — Docs: `doc/react_props.txt`, `doc/tags`, README entry (S1, S3)
- [x] T5 — Spec: `tests/react_props_spec.lua` runnable with `nvim -l` (S1-S5)
- [x] T6 — Per-prop type (declared, else inferred) and the buffer path in the header (S2)
- [x] T7 — `:ReactPropsGoto` + `<leader>rP`: jump to the definition in this buffer (S6)
- [x] T8 — Spec and help for types, path and navigation (S2, S6)
- [x] T9 — Resume the grammar gaps: inline object type, `React.FC<Props>`,
  `forwardRef`/`memo`, and bare `props` parameters (S2)
- [x] T10 — Stage 2: follow a relative import and describe the component there (S4)
- [x] T11 — Stage 3: LSP definition fallback, and goto that opens the file (S4, S6)
- [x] T12 — Spec and help for the resolution order (S4, S6)

Route: inline (Writer rule did not fire — the extractor and the panel are one
dependent unit, and each is smaller than a subagent start). Verification: inline
(no high-risk item in the diff: a local viewer, no stored data, no credentials,
no contract others consume, no concurrency, no delivery).

Evidence:

- `nvim -l tests/react_props_spec.lua` → `all 53 checks passed`
- `nvim -l tests/json_to_ts_spec.lua` → `all 29 checks passed` (no regression)
- after T6-T8: `nvim -l tests/react_props_spec.lua` → `all 65 checks passed`
- after T9 (grammar gaps): `all 83 checks passed`, then `all 88 checks passed`
- after T10 (stage 2): `all 125 checks passed`
- after T11 (stage 3 + cross-file goto): `all 156 checks passed`
- end-to-end with real files (`.rp-check/App.tsx` importing `./components/Btn`):
  `size · "sm" | "lg"` came from the other file, `origin = "import"`, header
  `DECLARED  BtnProps  ·  function, .rp-check/components/Btn.tsx:7`, and
  `:ReactPropsGoto` opened that file on line 7
- `npm`-less formatting check: no line over 120 cols in Lua, none over 78 in the
help file; `:helptags doc/` regenerates 14 `react_props*` tags
- parser probe: nvim 0.12.6, `tsx.so` at `~/.local/share/nvim/site/parser`, real
tree shapes captured before writing any code
- `:helptags doc/` → 12 `react_props*` tags generated; `:help react_props` opens

Commit: pending — the repo signs commits with an SSH key that the agent does not
hold, so the commit needs the human to load the key or authorize an unsigned one.

## Log

L1 (user, verbatim): "Vamos a construir un Visor de componentes de react. Debe ser un panel flotante que muestre las props de un componente bajo el cursor Tree-sitter(vim.treesitter) para que parsee el jsx/tsx"

L2 (user decisions, verbatim options): Origen → "Ambas: uso + definición"; Apertura → "Keymap explícito"; Alcance → "Solo el archivo actual".

L3 (defects found while verifying, fixed): (a) the prop name column was a fixed
width, so `data-testid"card"` ran the name into its value — the column is now
computed from the longest name at the site; (b) an optional prop that the site
does not pass was labelled `missing`, a false alarm — it now reads `absent`;
(c) a float taller than the screen is clipped by nvim in silence and the panel
does not take focus, so the content was unreachable — the panel now cuts itself
and prints `… +N more lines`.

L4 (commit blocked): `commit.gpgsign=true` with `gpg.format=ssh` and
`user.signingkey=~/.ssh/id_ed25519_signing.pub`; the agent at `SSH_AUTH_SOCK`
has no identities, so signing fails with `incorrect passphrase supplied to
decrypt private key` and no `ssh-askpass` exists. Needs a human decision:
load the key, or authorize an unsigned commit for this slice.

L5 (user, verbatim): "Cambiemos algo que muestre el tipo de las props, tambien
la ruta del archivo y podamos ir al archivo"

L6 (user decisions, verbatim options): Ir al archivo → "Saltar a la definición
en este buffer"; Tipo → "Ambos: declarado si existe, inferido si no";
Disparador → "Otro keymap en el buffer fuente". S4 ("Solo el archivo actual")
stays in force: the path shown is the current buffer's, and the jump lands in
the same buffer.

L7 (defect found while implementing T6): `v:match([[^["'`]])` closed the long
bracket string early on the backtick-plus-bracket and produced a malformed
pattern (`missing ']'`); replaced by comparing `v:sub(1, 1)` against each quote
character, which needs no pattern at all.

L8 (user, verbatim): "Hay un bug cuando despliego no aparecen los tipo al parecer
como el componente no esta en buffer el lsp no alcanza a identificar los tipo
del componente y tampoco va al componente por que el lsp no lo alcanza como
podemos solucionar eso"

L9 (diagnosis, L8): the LSP is not involved at all; the reported symptoms mixed
four real grammar defects (fixed in T9) with the S4 boundary doing what it was
asked to do. Reproduced before concluding: inline `object_type` lost every prop
that was not destructured, `React.FC<Props>` on the declarator was discarded,
`forwardRef`/`memo` yielded no definition, and a bare `props` parameter became a
prop named "props". Also fixed the honest label: an inline type and plain
destructuring both rendered as "destructured params".

L10 (user decision, verbatim option): "C · Híbrido: buffer → import → LSP".

L11 (T10/T11 evidence): stage 2 handles named, default, aliased and namespace
imports and probes `.tsx`/`.ts`/`.jsx`/`.js` plus `/index` variants; stage 3
uses `client:request_sync("textDocument/definition", ...)` because
`vim.lsp.buf_request_sync` is deprecated in this build, and converts the byte
column to and from the client's offset encoding with `vim.str_utfindex` /
`vim.str_byteindex`. The spec starts an in-process fake LSP client for the
request-shape checks and leaves it running until nvim exits (0.12's
`vim.lsp.stop_client` is deprecated). The old check that made `vim.lsp` raise
to prove the LSP was never touched was replaced by "a same-buffer definition
never reaches the LSP seam", which is the bound S4 now actually has; the
`vim.fn.system` guard stayed, so the feature still never shells out.
