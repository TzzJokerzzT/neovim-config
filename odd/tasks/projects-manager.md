# Projects — gestor de proyectos para Neovim

Plugin local, extraíble a su propio repo, en `~/.config/nvim/projects/` (`lua/projects/`,
`plugin/projects.lua`, `doc/projects.txt`, `tests/`), cargado por lazy.nvim con
`dir`, `lazy = true`, `cmd` y `keys`. Cero dependencias obligatorias: el selector por
defecto es `vim.ui.select` y hay ventana flotante propia configurable.

## Specs

S1 — Detección de raíz (user, verbatim): "al abrir Neovim o un archivo, el plugin busca
la raíz del proyecto subiendo por los directorios hasta encontrar un patrón (.git,
package.json, Cargo.toml, go.mod, Makefile, etc.)" y "Detección automática de raíz con
patrones configurables". La búsqueda es ascendente, desde el archivo o el cwd, y devuelve
el directorio más cercano que contenga cualquiera de los patrones configurados (archivo,
directorio o glob). Sin patrón no hay proyecto: no se inventa una raíz.

S2 — Registro persistente y atómico (user, verbatim): "guarda esa raíz en una lista
persistente (un JSON en vim.fn.stdpath("data")), con metadatos como nombre, último acceso
y número de aperturas" y "escribir el JSON de forma atómica (archivo temporal y
renombrar) para no corromper datos". Cada escritura va a un temporal en el mismo
directorio y se publica con `rename`; nunca se escribe el archivo final en sitio. Una
escritura fallida deja intacto el archivo anterior y no deja temporales.

S3 — Selector (user, verbatim): "un comando (:Projects) abre un selector con los proyectos
guardados", "Selector con vim.ui.select (sin dependencias)" y "si dependencias
obligatorias puedes vim.ui.select por defecto para integrar pickers como opcionales".
`:Projects` abre el selector; sin pickers instalados usa `vim.ui.select`; con
`picker = "telescope" | "fzf-lua" | "snacks" | "window" | "auto"` usa el adaptador
disponible y cae a `vim.ui.select` cuando no lo está.

S4 — Cambio de proyecto (user, verbatim): "al elegir uno, cambia el directorio de trabajo
(cd, tcd o lcd), restaura la sesión si existe y ejecuta hooks." y "Cambio de directorio
con alcance configurable: global, por tab o por ventana". Alcance `global` → `:cd`,
`tab` → `:tcd`, `window` → `:lcd`. El orden es fijo: `on_leave` del proyecto anterior →
cambio de cwd → restauración de sesión → `on_enter` del nuevo → `User ProjectsEnter`.

S5 — Alta y baja manual (user, verbatim): "Lista persistente de proyectos, con agregar y
eliminar manual (:ProjectAdd, :ProjectRemove)". `:ProjectAdd [path]` registra (o
re-registra) un proyecto; `:ProjectRemove [path]` lo elimina del registro sin tocar el
disco.

S6 — Orden (user, verbatim): "Ordenar por proyectos recientes". El selector lista
primero los fijados (S10) y después por `last_access` descendente.

S7 — Sesiones por proyecto (user, verbatim): "guardar y restaurar buffers, splits y
posición del cursor (con :mksession o un formato propio)". Se guarda una sesión por
proyecto al salir del proyecto y al cerrar Neovim; se restaura al entrar si existe.

S8 — Pickers opcionales con preview (user, verbatim): "extensión para Telescope,
fzf-lua y snacks.nvim, con preview del README o del árbol de archivos". Los tres
muestran el README (o un árbol acotado): telescope y snacks con su previewer,
fzf-lua con un comando fzf `--preview` sobre la ruta que viaja en el primer
campo de cada ítem.

S9 — Escaneo de carpetas (user, verbatim): "indicar ~/dev y que descubra todos los repos
dentro". `:ProjectScan [path...]` recorre las rutas configuradas (o las dadas) hasta
`scan.depth`, detecta raíces con los patrones de S1 y las registra. Nunca se ejecuta al
arrancar (S22).

S10 — Favoritos y etiquetas (user, verbatim): "Favoritos/pins y etiquetas (por ejemplo
work, personal)".

S11 — Archivos fijados por proyecto (user, verbatim): "Archivos fijados por proyecto
(estilo harpoon)": añadir, listar, abrir y quitar archivos por proyecto.

S12 — Hooks (user, verbatim): "Hooks: on_enter, on_leave para ejecutar comandos, cambiar
el tema, activar un LSP o variables de entorno". `hooks.on_enter` / `hooks.on_leave`
aceptan función o lista de funciones y reciben `(entry, ctx)` con `ctx.previous`.

S13 — Autocmd opcional (user, verbatim): "Autocmd opcional que cambia el cwd
automáticamente al abrir un archivo". Desactivado por defecto; se activa con
`auto_switch = true` y respeta el alcance de S4.

S14 — Configuración local con confianza (user, verbatim): "leer un .nvim.lua o
.project.json en la raíz (con confirmación de confianza, ya que ejecutar código es
riesgoso; Neovim ya tiene vim.secure.read)" y "seguridad nunca ejecutar configuración
local sin confirmación". `.project.json` es dato puro (JSON) y no ejecuta nada.
`.nvim.lua` se lee con `vim.secure.read` y solo se ejecuta tras confirmación explícita
(`once` / `always` / `deny`) ligada al hash del archivo; si el hash cambia se vuelve a
preguntar. `deny` no ejecuta nada.

S15 — Tareas por proyecto (user, verbatim): "Comandos/tareas por proyecto: definir
build, test y run y ejecutarlos en un terminal". Se declaran en la config local o en
`opts.tasks.defaults`; `:ProjectTask [name]` las ejecuta en un terminal dentro del cwd
del proyecto.

S16 — Git (user, verbatim): "mostrar la rama actual y el estado en el selector". Rama,
suciedad y divergencia se muestran en cada fila. La fila solo lee la caché y
nunca lanza un proceso; `prefetch()` refresca en segundo plano (al entrar,
registrar o escanear, y al abrir el selector) y re-renderiza al llegar la
respuesta. Un `git status --porcelain=v2 --branch` da rama, divergencia y
suciedad juntos.

S17 — Monorepos y workspaces (user, verbatim): "Soporte de monorepos y workspaces:
subproyectos dentro de una raíz". Se leen `package.json` (`workspaces`),
`pnpm-workspace.yaml`, `go.work` y `[workspace]` de `Cargo.toml`, y el selector permite
entrar a la raíz o a un subproyecto.

S18 — Proyectos remotos SSH (user, verbatim): "Soporte para proyectos remotos (SSH)".
Un proyecto puede declarar `remote = { host, path }`; las tareas se ejecutan por
`ssh` (nunca por un shell local), git se decora desde la caché remota y el cwd
local no cambia. El argv es `{ "ssh", <ssh_args>, "--", <host>, <línea remota> }`:
`--` cierra las opciones antes del host, la ruta remota se cita una sola vez y un
host con espacios o que empiece por `-` se rechaza con error.

S19 — Notas y TODOs por proyecto (user, verbatim): "Notas o TODOs por proyecto".

S20 — Statusline (user, verbatim): "Statusline: función para mostrar el nombre del
proyecto actual (lualine, etc.)".

S21 — `:checkhealth` propio (user, verbatim): ":checkhealth propio para diagnosticar
problemas".

S22 — Carga y arranque (user, verbatim): "Con carga perezoda lazy = true, con comandos
definidos, y que no escanee el disco en el arranque". El spec de lazy declara `cmd` y
`keys`; `setup()` no escanea disco ni detecta raíces al arrancar: solo la primera
llamada a un comando, al autocmd de S13 o a la API hace trabajo.

S23 — API pública (user, verbatim): "api publica calara para que otros plugins puedan
integrarse". `require("projects")` expone `setup`, `config`, `design`, `current`,
`list`, `get`, `add`, `remove`, `open`/`enter`, `leave`, `select`, `detect_root`,
`workspaces`, `scan`, `pin`, `unpin`, `tag`, `untag`, `files`, `notes`, `todo`,
`todos`, `statusline`, `reload`, los namespaces `session`, `tasks`, `git`,
`remote`, `hooks`, `picker`, `health`, `detect`, `local_config` y los eventos
`User ProjectsEnter` / `User ProjectsLeave`.

S24 — Configuración (user, verbatim): "configuración setup(opts)". Todo tiene default;
`setup(opts)` mezcla profundo, valida enums y falla con mensaje claro ante un valor
inválido.

S25 — Diseño de ventana (user, verbatim): "Tambien poder elegir y customizar el diseño de
la ventana". `design` permite `layout = "float" | "split" | "dropdown"`, tamaño, borde,
posición, título, `winblend`, `preview`/`preview_ratio`, iconos,
`separators = { cursor, blank, field }`, `rows` (función propia de fila) y
keymaps del selector propio.

## Tasks

- [x] T1 — Config y valores por defecto validados (S24) — inline — commit 1
- [x] T2 — Detección de raíz y workspaces (S1, S17) — inline — commit 1
- [x] T3 — Store JSON atómico con metadatos, pins, etiquetas, notas y archivos (S2, S10, S11, S19) — inline — commit 1
- [x] T4 — Sesiones por proyecto (S7) — inline — commit 2
- [x] T5 — Cambio de proyecto, scopes, hooks y autocmd (S4, S12, S13) — inline — commit 2
- [x] T6 — Selector propio con diseño configurable y preview (S3, S8, S25) — inline — commit 3
- [x] T7 — Pickers opcionales (telescope, fzf-lua, snacks) (S8) — inline — commit 3
- [x] T8 — Escaneo de carpetas, alta y baja manual (S9, S5) — inline — commit 2
- [x] T9 — Config local con confianza y tareas en terminal (S14, S15) — inline — commit 4
- [x] T10 — Git, remotos SSH, statusline y checkhealth (S16, S18, S20, S21) — inline — commit 4
- [x] T11 — API pública, eventos, comandos y spec de lazy (S22, S23) — inline — commit 5
- [x] T12 — Specs ejecutables con `nvim -l`, doc y README (S1-S25) — inline — commit 5

## Log

L1 (user, verbatim): "Quiero que crees un gestor de proyectos para neovim con las
siguientes especificaciones: …" (mensaje completo con flujo básico, features MVP,
intermedio y avanzado, y las notas de carga perezosa, JSON atómico, vim.ui.select por
defecto, API pública, setup(opts), seguridad de configuración local y diseño de ventana
customizable).

L2 (user, respuesta a la pregunta de alcance): "Todo: MVP + intermedio + avanzado".

L3 (evidence, this session): specs run headless with `nvim -l` and assert through
the public interface. `projects/tests/run.sh` is green: core 81/81, switch 53/53,
ui 55/55, integrations 60/60, api 57/57 (306 assertions). Real-git checks ran on
a throwaway repository; ssh, telescope, fzf-lua and snacks are covered through
injected stubs. Lazy-loading check: `setup()` leaves `detect.root` uncalled and
creates no registry file, and no autocmd is installed while `auto_switch = false`.

L4 (commits, in order): 76d2031 core (config, detection, store) · bcb081a
enter/leave, sessions, scan, add/remove · 4ec860e selector window + pickers ·
864f19a local config trust, tasks, git, ssh, statusline, health · 2b6e12d API,
commands, docs, lazy spec · df4490d lazy-spec assertion (api spec now 63).
Total: 312 assertions across five spec files, `./tests/run.sh` green.

L5 (revisión independiente, hallazgos y correcciones): el verificador encontró
S8 (fzf-lua sin preview), S16 (la fila bloqueaba 402 ms por proyecto sin caché),
S18 (tareas remotas por shell local; `--` después del host; git remoto
inaccesible por API), S23 (`todos` y `hooks` ausentes) y S25 (`separators`
inexistente). Corregido: preview fzf por comando `--preview`; filas que solo
leen caché con `prefetch()` asíncrono y re-render; tareas remotas por argv de
`ssh` con `--` antes del host y validación de host; `hooks` como módulo con
registro en runtime; `design.separators`; `todos`, `hooks` y `remote` en la API;
escritura del registro con `fsync` real y aviso cuando falla; opciones muertas
eliminadas (`session.format` json, `remote.open`) o implementadas
(`picker_options`, `tasks.terminal.auto_close`); aserciones tautológicas del
spec reemplazadas y patrón frágil del tmpdir escapado con `vim.pesc`. Nuevo
`tests/regressions_spec.lua` (42 aserciones) fija cada hallazgo. Total: 358.

L6 (segunda revisión independiente del arreglo): S8, S18 y S23 pasan con
pruebas reales (fzf 0.75 en pty con ruta hostil, `--` antes del host y host
inválido rechazado, superficie completa). Dos hallazgos nuevos corregidos:
S16 — `remember()` invocaba el callback antes de escribir la caché, así que el
re-render veía el último proyecto sin decorar; ahora la caché se escribe antes
del callback y `:ProjectScan` también hace prefetch; S25 — la ventana
hardcodeaba `"> "` / `"  "` y solo `field` se respetaba; ahora usa
`separators.cursor` / `separators.blank` a través de `rows.cursor_line`.
Además: `store.persist()` también en `scan` y en el hash de confianza (para que
un fallo de guardado se reporte), bucle de escritura corta en `fs_write`,
árbol fzf acotado con `find -maxdepth` en vez de `ls -A`, y docs de
`picker_options` y `tasks.terminal.auto_close`. Los dos nuevos tests de
regresión (orden caché→callback y separadores de la ventana) fallan contra el
código anterior: mutación verificada 48/50. Total: 366 en este config, 361 en
un checkout suelto.
