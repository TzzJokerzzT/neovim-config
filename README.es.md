# Configuración de Neovim (LazyVim + Omarchy)

[English](README.md) | **Español** | [Referencia de dependencias externas](doc/external-dependencies.md)

Configuración de Neovim basada en [LazyVim](https://github.com/LazyVim/LazyVim) (Neovim `>= 0.10`, probada en `0.12.6`) optimizada para desarrollo en TypeScript/JavaScript, React, Astro, Tailwind CSS y Rust. Combina `f:st` como explorador de archivos flotante por defecto con `snacks.picker`, autodetección por proyecto de Biome/ESLint/Prettier, depuración DAP para JS/TS y Rust, plugins locales propios (`projects`, `json_to_ts`, `react_props`, `pomodoro`) y sincronización de temas en vivo con el escritorio **Omarchy**.

> [!IMPORTANT]
> **Configuración optimizada para Omarchy.** Esta configuración se integra directamente con [Omarchy](https://omarchy.org/) (enlace simbólico al tema activo, recarga en vivo con `LazyReload`, transparencia de terminal y puente de portapapeles para Wayland/`tmux`/SSH). **Si la utilizas fuera de Omarchy, debes modificar los archivos acoplados a Omarchy** descritos en [Uso fuera de Omarchy](#uso-fuera-de-omarchy) para que los temas, la opacidad y el portapapeles funcionen correctamente en tu sistema.

---

## Inicio rápido

1. **Instala los prerrequisitos:** Neovim `>= 0.10`, `git`, una Nerd Font, Node.js, un compilador de C (`gcc` o `clang`), además de `fs`, `fd` y `rg` (ver [Dependencias externas e instalación](#dependencias-externas-e-instalación)).
2. **Respalda tu configuración actual y clona el repositorio** en `~/.config/nvim`:
   ```sh
   mv ~/.config/nvim ~/.config/nvim.bak
   git clone <url-de-tu-repositorio> ~/.config/nvim
   ```
3. **Adapta la configuración si no usas Omarchy:** Revisa la sección [Uso fuera de Omarchy](#uso-fuera-de-omarchy) antes de abrir Neovim.
4. **Inicia Neovim:** `lazy.nvim` se instala automáticamente y descarga los **78 plugins activos** fijados en `lazy-lock.json`.
5. **Instala las herramientas locales por máquina:** Ejecuta `:Mason` dentro de Neovim para instalar los servidores LSP, formateadores, linters y adaptadores DAP en `~/.local/share/nvim/mason`.
6. **Verifica el entorno:** Ejecuta `fs --version` en tu terminal y `:checkhealth` + `:checkhealth projects` dentro de Neovim.

---

## Optimización para Omarchy y uso fuera de Omarchy

### Por qué es óptima en Omarchy

- **Recarga en vivo del tema del escritorio:** Omarchy actualiza `~/.local/state/omarchy/current/theme/neovim.lua` (enlazado desde `lua/plugins/theme.lua`) y dispara `User LazyReload` para que `lua/plugins/omarchy-theme-hotreload.lua` cambie el esquema de color y reaplique la transparencia sin reiniciar Neovim.
- **Catálogo de temas preconfigurado:** `lua/plugins/all-themes.lua` declara 20 plugins de temas en carga diferida (`lazy = true`) para que el selector de Omarchy pueda cambiar entre ellos al instante sin clonar durante el cambio.
- **Transparencia de terminal:** `plugin/after/transparency.lua` y `lua/plugins/lualine-transparent.lua` limpian los fondos de los grupos de resaltado para integrarse con terminales transparentes en Omarchy.
- **Portapapeles remoto y Wayland:** `lua/config/remote_clipboard.lua` (cargado desde `lua/config/options.lua`) gestiona Wayland (`wl-copy`/`wl-paste`), `tmux`, `herdr`, SSH y OSC 52 sin bloquear el pegado cuando la terminal no responde consultas OSC 52.

### Uso fuera de Omarchy

Si utilizas macOS, X11 o cualquier distribución Linux sin Omarchy, aplica los cambios indicados en la siguiente tabla:

| Archivo | Comportamiento en Omarchy | Cambio requerido fuera de Omarchy |
|---|---|---|
| `lua/plugins/theme.lua` | Enlace simbólico hacia `~/.local/state/omarchy/current/theme/neovim.lua` (`omacom/aether.nvim` + esquema de color de LazyVim). | Elimina el enlace simbólico (quedará roto sin Omarchy) o reemplázalo por un archivo Lua normal que devuelva `{ { "LazyVim/LazyVim", opts = { colorscheme = "<tu-tema>" } } }`. |
| `lua/plugins/omarchy-theme-hotreload.lua` | Escucha `User LazyReload` para recargar `plugins.theme`, aplicar el esquema de color y cargar `plugin/after/transparency.lua`. | Elimina el archivo o agrega `enabled = false` a su especificación. |
| `lua/plugins/all-themes.lua` | Predeclara 20 temas en modo `lazy = true` para el cambio instantáneo de Omarchy. | Opcional: elimina los temas que no utilices para reducir el espacio en disco y simplificar `lazy-lock.json`. |
| `plugin/after/transparency.lua` y `lua/plugins/lualine-transparent.lua` | Limpia el color de fondo de `Normal`, `NormalFloat`, `StatusLine`, `CursorLine` y las secciones centrales `b`/`c` de Lualine. | Elimina o desactiva ambos archivos si usas una terminal opaca o prefieres fondos sólidos del esquema de color. |
| `lua/config/remote_clipboard.lua` (vía `lua/config/options.lua`) | Inspecciona procesos padre en `/proc/` (Linux) y configura `wl-copy`/`wl-paste`, `tmux` y OSC 52. | Quita `require('config.remote_clipboard').setup()` de `lua/config/options.lua` en macOS/X11/entornos sin Omarchy (o desactívalo con `vim.g.omarchy_remote_clipboard_sync = false` / `vim.g.omarchy_remote_clipboard_osc52 = false`). |

---

## Arquitectura de la configuración

### Opciones base y extras de LazyVim

- **Opciones (`lua/config/options.lua`):** `relativenumber = false`, `vim.g.autoformat = true`, `vim.g.lazyvim_prettier_needs_config = true` (evita que Prettier formatee proyectos que usan Biome) y `remote_clipboard.setup()`.
- **Extras en `lua/config/lazy.lua`:** `lang.typescript`, `formatting.prettier`, `linting.eslint`, `dap.core`, `lang.json`, `lang.markdown`.
- **Extras en `lazyvim.json`:** `ai.copilot-native`, `coding.mini-surround`, `lang.astro`, `lang.rust`, `lang.tailwind`, `lang.toml`.
- **Funcionalidades deshabilitadas:** alertas de novedades de LazyVim/Neovim (`lua/plugins/disable-news-alert.lua`), `oil.nvim`, `snacks.explorer`, `snacks.scroll`, `bufferline.nvim`, `sidekick.nvim`, `summon.nvim` y el servidor LSP `angularls`.

### Autodetección de herramientas JS/TS por proyecto

`lua/plugins/project-tools.lua`, `lua/plugins/lsp-local-binaries.lua` y `lua/config/autocmds.lua` aíslan automáticamente Biome, ESLint y Prettier según la raíz de cada proyecto (incluidos monorepos):

- **Proyectos con Biome (`biome.json` / `biome.jsonc`):** el LSP de `biome` busca hacia arriba la raíz de configuración, detiene cualquier cliente `eslint` en el buffer y Conform ejecuta únicamente `biome-check`.
- **Proyectos con ESLint / Prettier:** Conform omite `biome-check` y ejecuta `prettier` cuando no hay Biome; `eslint` cubre archivos JS/TS/JSX/TSX/Vue/Astro.
- **Notificación por directorio:** `autocmds.lua` muestra una notificación única por directorio con `package.json` indicando las herramientas detectadas.

### Navegación, depuración, autocmds y pruebas

- **Explorador único + buscador TUI:** `f:st` (`fs`) gestiona la navegación de directorios y buffers de carpeta (`nvim .`, `:e dir/`) en una terminal flotante de Snacks (`-`, `<leader>e`, `<leader>E`, `<leader>fe`, `<leader>fE`, `<leader>fo`, `<leader>fO`, `<C-t>` para cerrar), mientras `snacks.picker` cubre los selectores difusos y de TODOs (`<leader>ff`, `<leader>st`, `<leader>sT`).
- **Depuración (`nvim-dap`):** integra `dap.core` + `lang.typescript` + `lang.rust` (`rustaceanvim` + `codelldb`), ampliado mediante `lua/lib/dapjs.lua` y `lua/plugins/dap.lua` para usar `js-debug-adapter` (`pwa-node`) de Mason sin sobrescribir las configuraciones base de LazyVim (`<leader>dS` abre `dap.session()`).
- **Autocmds (`lua/config/autocmds.lua`):** detección de herramientas del proyecto, verificación única por sesión de `fs`/`fd`/`rg` (`lua/config/toolcheck.lua`) y notificaciones de inicio/fin al grabar macros.
- **Pruebas automatizadas:** se ejecutan en modo headless con `nvim --clean`:
  ```sh
  for spec in tests/*_spec.lua; do nvim --clean -l "$spec"; done   # 6 specs: c_viper, dapjs, fist, json_to_ts, react_props, toolcheck (351 comprobaciones)
  bash projects/tests/run.sh                                        # suite de pruebas del plugin projects
  ```

### Resumen de atajos personalizados

| Atajo | Modo | Acción | Origen |
|---|---|---|---|
| `-`, `<leader>e/E/fe/fE` | `n` | Abrir explorador flotante `f:st` (actual / raíz / cwd) | `lua/plugins/fist.lua` |
| `<leader>fo` / `<leader>fO` | `n` | Abrir `f:st` (archivos) / búsqueda `rg` (`<C-t>` cierra el proceso) | `lua/plugins/fist.lua` |
| `<leader>fs` | `n`, `x` | Buscar y reemplazar en el buffer con `rip-substitute` | `lua/plugins/ripsubsitute.lua` |
| `<leader>cp` / `<C-s>` | `n` | Copiar ruta relativa / guardar archivo con notificación | `lua/config/keymaps.lua` |
| `<leader>bq` | `n` | Cerrar todos los buffers excepto el actual | `lua/config/keymaps.lua` |
| `<C-b>` / `<C-d>` / `<C-v>` | `i` | Borrar palabra adelante / borrar línea / pegar portapapeles | `lua/config/keymaps.lua` |
| `<A-j>` / `<A-k>` | `i` | Mover línea actual hacia abajo / arriba | `lua/config/keymaps.lua` |
| `<leader>k` | `n` | Hover LSP mejorado (expande interfaces y tipos en TypeScript) | `lua/config/keymaps.lua` |
| `<leader>ts` | `n` | Ordenar clases de Tailwind CSS (`:TailwindSort`) | `lua/config/keymaps.lua` |
| `<leader>mp` | `n` | Vista previa Markdown en navegador (`:MarkdownPreview`) | `lua/config/keymaps.lua` |
| `<leader>mw` / `mt` / `md` | `n` | Vista previa en Neovim / en pestaña / demo (`md-render.nvim`) | `lua/plugins/markdownrender.lua` |
| `<leader>mn` / `<leader>ms` | `n` | Abrir nota adhesiva / explorar notas adhesivas | `lua/plugins/stickynotes.lua` |
| `<leader>ms` / `<leader>mh` | `n` | Atajos heredados `:Shades` / `:Huefy` (`nvzone/minty` no instalado) | `lua/config/keymaps.lua` |
| `gzd` / `gpD` / `gpi` / `gpy` / `gpr` / `gP` | `n` | `goto-preview`: definición / declaración / implementación / tipo / referencias / cerrar | `lua/plugins/gotopreview.lua` |
| `<leader>dS` | `n` | Abrir sesión activa de DAP (`dap.session()`) | `lua/plugins/dap.lua` |
| `<leader>jt` | `n`, `x` | Convertir JSON u objeto literal a tipos TypeScript (`:JsonToTs`) | `plugin/json_to_ts.lua` |
| `<leader>rp` / `<leader>rP` | `n` | Panel de props React / ir a la definición del componente | `plugin/react_props.lua` |
| `<leader>Pp/Pa/Ps/Pt/Pf/Pn/Pw` | `n` | `projects`: selector, agregar, escanear, tareas, archivos, notas, workspaces | `lua/plugins/projects.lua` |

---

## Catálogo completo de plugins

La configuración carga **78 plugins activos** en `lazy.nvim` (**56 plugins funcionales** listados a continuación + **22 plugins de temas** en [Temas](#temas)), junto con módulos locales auxiliares y especificaciones desactivadas.

### Núcleo e infraestructura (12)

| Plugin | Repositorio | Descripción |
|---|---|---|
| `lazy.nvim` | `folke/lazy.nvim` | Gestor de plugins con carga diferida y bloqueo de versiones en `lazy-lock.json`. |
| `LazyVim` | `LazyVim/LazyVim` | Distribución base de Neovim que aporta opciones por defecto, extras y atajos. |
| `snacks.nvim` | `folke/snacks.nvim` | Selector, notificaciones, terminal flotante (`f:st`), vista de imágenes y dashboard personalizado de Zelda (`lua/plugins/dashboard.lua`). |
| `plenary.nvim` | `nvim-lua/plenary.nvim` | Biblioteca de utilidades Lua requerida por múltiples plugins. |
| `nui.nvim` | `MunifTanjim/nui.nvim` | Componentes de interfaz utilizados por Noice y ventanas flotantes. |
| `nvim-nio` | `nvim-neotest/nvim-nio` | Primitivas de E/S asíncronas requeridas por `nvim-dap-ui`. |
| `which-key.nvim` | `folke/which-key.nvim` | Menú emergente interactivo con los atajos disponibles. |
| `persistence.nvim` | `folke/persistence.nvim` | Guardado y restauración automática de sesiones por directorio de trabajo. |
| `lazydev.nvim` | `folke/lazydev.nvim` | Configura LuaLS con las definiciones de tipos de Neovim y LazyVim. |
| `mini.icons` | `nvim-mini/mini.icons` | Proveedor de iconos usado por los componentes de LazyVim. |
| `nvim-web-devicons` | `nvim-tree/nvim-web-devicons` | Iconos Nerd Font por tipo de archivo para Oil, Incline y `md-render.nvim`. |
| `volt` | `nvzone/volt` | Framework ligero de interfaz requerido por `triforce.nvim`. |

### Navegación, búsqueda y gestión de proyectos (7)

| Plugin | Repositorio / Ruta | Descripción |
|---|---|---|
| `oil.nvim` *(deshabilitado)* | `stevearc/oil.nvim` | Configuración previa del explorador flotante basado en buffer (`lua/plugins/oil.lua`), deshabilitada en `lua/plugins/disabled.lua` en favor de `f:st`. |
| `flash.nvim` | `folke/flash.nvim` | Saltos rápidos por etiquetas y navegación mejorada en búsquedas. |
| `grug-far.nvim` | `MagicDuck/grug-far.nvim` | Interfaz de búsqueda y reemplazo en todo el proyecto. |
| `nvim-rip-substitute` | `chrisgrieser/nvim-rip-substitute` | Ventana emergente interactiva de búsqueda y reemplazo con regex en el buffer actual (`lua/plugins/ripsubsitute.lua`). |
| `todo-comments.nvim` | `folke/todo-comments.nvim` | Resalta y busca etiquetas `TODO`/`FIXME`/`NOTE` (vía Snacks `<leader>st` / `<leader>sT`). |
| `trouble.nvim` | `folke/trouble.nvim` | Visor unificado de diagnósticos, referencias, quickfix y símbolos. |
| `projects` | `projects/` (`lua/plugins/projects.lua`) | Gestor de proyectos local en carga diferida: detección de raíz, registro JSON atómico, sesiones, workspaces de monorepo, tareas, estado git, remotos SSH, notas/TODOs, archivos fijados y `:h projects`. |

### LSP, autocompletado, formateo y linting (12)

| Plugin | Repositorio | Descripción |
|---|---|---|
| `nvim-lspconfig` | `neovim/nvim-lspconfig` | Configuraciones de servidores LSP adaptadas para `root_dir` de Biome en monorepos, tipos de archivo en ESLint y `angularls` desactivado. |
| `mason.nvim` | `mason-org/mason.nvim` | Gestor de paquetes para instalar servidores LSP, adaptadores DAP, linters y formateadores. |
| `mason-lspconfig.nvim` | `mason-org/mason-lspconfig.nvim` | Conecta los servidores instalados por Mason con `nvim-lspconfig`. |
| `blink.cmp` | `saghen/blink.cmp` | Motor de autocompletado de alto rendimiento para LSP, snippets, rutas y buffers. |
| `friendly-snippets` | `rafamadriz/friendly-snippets` | Colección de snippets para múltiples lenguajes usada por `blink.cmp`. |
| `conform.nvim` | `stevearc/conform.nvim` | Formateador asíncrono configurado con exclusión mutua entre `biome-check` y `prettier` (`lua/plugins/project-tools.lua`). |
| `nvim-lint` | `mfussenegger/nvim-lint` | Integración de linters asíncronos en LazyVim. |
| `SchemaStore.nvim` | `b0o/SchemaStore.nvim` | Catálogo de esquemas JSON y YAML para `jsonls`. |
| `goto-preview` | `rmagatti/goto-preview` | Previsualización en ventana flotante de definiciones, declaraciones, implementaciones, tipos y referencias (`lua/plugins/gotopreview.lua`). |
| `tailwind-tools` | `luckasRanarison/tailwind-tools.nvim` | Ordenamiento de clases Tailwind CSS (`:TailwindSort`), ocultamiento y utilidades de color (`lua/plugins/tailwind-sorter.lua`). |
| `rustaceanvim` | `mrcjkb/rustaceanvim` | Integración avanzada de `rust-analyzer`, acciones de Cargo y depuración con `codelldb`. |
| `crates.nvim` | `Saecki/crates.nvim` | Diagnósticos de versiones, autocompletado y gestión de dependencias en `Cargo.toml`. |

### Sintaxis, Treesitter y edición (8)

| Plugin | Repositorio | Descripción |
|---|---|---|
| `nvim-treesitter` | `nvim-treesitter/nvim-treesitter` | Análisis sintáctico, resaltado e indentación estructural. |
| `nvim-treesitter-textobjects` | `nvim-treesitter/nvim-treesitter-textobjects` | Objetos de texto y movimientos basados en nodos de Treesitter. |
| `nvim-ts-autotag` | `windwp/nvim-ts-autotag` | Cierra y renombra automáticamente etiquetas HTML, JSX, TSX y Astro. |
| `ts-comments.nvim` | `folke/ts-comments.nvim` | Comentarios sensibles al contexto para archivos mixtos (JSX, Astro, Vue). |
| `mini.ai` | `nvim-mini/mini.ai` | Objetos de texto `a`/`i` extendidos (argumentos, llamadas a función, comillas, bloques). |
| `mini.pairs` | `nvim-mini/mini.pairs` | Cierre automático de paréntesis, corchetes, llaves y comillas. |
| `mini.surround` | `nvim-mini/mini.surround` | Añade, elimina y reemplaza delimitadores envolventes. |
| `nvim-colorizer.lua` | `catgoose/nvim-colorizer.lua` | Vista previa de colores en línea para hex, CSS, `oklch()` y clases Tailwind (`lua/plugins/colorizer.lua`). |

### Depuración / DAP (4)

| Plugin | Repositorio | Descripción |
|---|---|---|
| `nvim-dap` | `mfussenegger/nvim-dap` | Cliente DAP ampliado por `lua/lib/dapjs.lua` y `lua/plugins/dap.lua` para JS/TS (`pwa-node`). |
| `nvim-dap-ui` | `rcarriga/nvim-dap-ui` | Paneles interactivos de depuración (variables, pila de llamadas, watches, REPL). |
| `nvim-dap-virtual-text` | `theHamsta/nvim-dap-virtual-text` | Texto virtual en línea con los valores de variables durante la depuración. |
| `mason-nvim-dap.nvim` | `jay-babu/mason-nvim-dap.nvim` | Conecta los adaptadores DAP de Mason (`js-debug-adapter`, `codelldb`) con `nvim-dap`. |

### Markdown y notas (5)

| Plugin | Repositorio | Descripción |
|---|---|---|
| `render-markdown.nvim` | `MeanderingProgrammer/render-markdown.nvim` | Renderizado visual dentro del buffer para encabezados, tablas, callouts y bloques de código (`lang.markdown`). |
| `markdown-preview.nvim` | `iamcco/markdown-preview.nvim` | Vista previa en vivo de Markdown en el navegador (`<leader>mp`, `lang.markdown`). |
| `md-render.nvim` | `delphinus/md-render.nvim` | Vista previa de Markdown dentro de Neovim en ventana flotante o pestaña (`lua/plugins/markdownrender.lua`). |
| `budoux.lua` | `delphinus/budoux.lua` | Dependencia opcional de `md-render.nvim` para división de líneas por frases CJK. |
| `Sticky-Notes-for-Nvim-` | `Sou1lah/Sticky-Notes-for-Nvim-` | Notas adhesivas flotantes y selector (`lua/plugins/stickynotes.lua`). |

### Interfaz, Git, barra de estado y productividad (8)

| Plugin | Repositorio / Ruta | Descripción |
|---|---|---|
| `lualine.nvim` | `nvim-lualine/lualine.nvim` | Barra de estado con modo, estadísticas de Triforce, temporizador Pomodoro, WakaTime asíncrono y secciones centrales transparentes (`lua/plugins/lualine.lua`, `lualine-transparent.lua`). |
| `noice.nvim` | `folke/noice.nvim` | Línea de comandos rediseñada, búsqueda inferior, paleta de comandos y bordes para documentación LSP (`lua/plugins/noice.lua`). |
| `incline.nvim` | `b0o/incline.nvim` | Etiqueta flotante superior derecha con el nombre del archivo e indicador `[+]` por ventana (`lua/plugins/incline.lua`). |
| `gitsigns.nvim` | `lewis6991/gitsigns.nvim` | Indicadores de cambios Git, blame en línea y acciones sobre hunks en el margen. |
| `smear-cursor.nvim` | `sphamba/smear-cursor.nvim` | Animación suave del cursor con estela y partículas (`lua/plugins/smear-cursor.lua`). |
| `triforce.nvim` | `DrKJeff16/triforce.nvim` | Gamificación temática de Zelda (XP, rangos, rachas y logros) mostrada en Lualine (`lua/plugins/triforce.lua`). |
| `vim-wakatime` | `wakatime/vim-wakatime` | Registro automático del tiempo de programación sincronizado con WakaTime (`lua/plugins/wakatime.lua`). |
| `theme-hotreload` | `lua/plugins/omarchy-theme-hotreload.lua` | Recarga el esquema de color activo de Omarchy y la transparencia ante el evento `User LazyReload`. |

### Módulos locales y scripts auxiliares

- **Puente `f:st` (`lua/lib/fist.lua`, `scripts/fist-open`, `lua/plugins/fist.lua`):** Explorador de archivos por defecto (`-`, `<leader>e/E/fe/fE`, además de capturar buffers de directorio con `nvim .` / `:e dir/`). Abre `fs` en una terminal flotante de Snacks (`<leader>fo`, `<leader>fO`), abre el archivo elegido en la instancia actual de Neovim mediante `$FIST_CHOICE_FILE` + `--remote-expr` + `fnameescape()`, y asigna `<C-t>` para finalizar y cerrar.
- **`json_to_ts` (`lua/lib/json_to_ts.lua`, `plugin/json_to_ts.lua`, `:h json_to_ts`):** Analizador tolerante de JSON y objetos literales que genera interfaces TypeScript con uniones anulables y fusión de arreglos (`:JsonToTs`, `<leader>jt`).
- **`react_props` (`lua/lib/react_props.lua`, `plugin/react_props.lua`, `:h react_props`):** Inspector flotante de props para componentes React (`<leader>rp`, `<leader>rP`) que resuelve en orden: buffer → importación relativa → definición LSP.
- **`pomodoro` (`lua/lib/pomodoro.lua`, `ringtone/phone.mp3`):** Temporizador Pomodoro propio integrado en Lualine con sonido de alerta de descanso mediante `mpv`.
- **`enhanced_hover` (`lua/lib/enhanced_hover.lua`):** Expande interfaces y alias de tipos de TypeScript en el hover LSP (`<leader>k`).
- **`dapjs` (`lua/lib/dapjs.lua`):** Fusiona de forma idempotente las configuraciones de `js-debug-adapter` (Mason) sobre la configuración DAP de TypeScript de LazyVim.
- **`snacks-image-fix` (`plugin/snacks-image-fix.lua`):** Parche local reversible que corrige dos errores de `snacks.image` al eliminar placements y restablecer `self.sent = false`.
- **`toolcheck` (`lua/config/toolcheck.lua`):** Comprobación única por sesión al inicio que advierte si falta `fs`, `fd` o `rg`.
- **`remote_clipboard` (`lua/config/remote_clipboard.lua`):** Puente de portapapeles para Wayland, `tmux`, `herdr`, SSH y OSC 52.

### Plugins deshabilitados explícitamente

- `stevearc/oil.nvim`, `akinsho/bufferline.nvim`, `folke/sidekick.nvim`, `salkhalil/summon.nvim`, `snacks.explorer`, `snacks.scroll`, el LSP `angularls` y los avisos de novedades de LazyVim/Neovim (`lua/plugins/disabled.lua`, `snacks-animated-scrolling-off.lua`, `lsp-local-binaries.lua`, `disable-news-alert.lua`).

---

## Temas

La apariencia se organiza en tres capas: **el enlace simbólico vivo de Omarchy** (`lua/plugins/theme.lua` + `omarchy-theme-hotreload.lua` + `plugin/after/transparency.lua`), **un conjunto de temas preinstalados** (`lua/plugins/all-themes.lua`) y **esquemas de color locales personalizados** (`lua/plugins/colorscheme.lua` + `colors/`).

### Esquemas de color locales propios

| Tema | Estado | Ubicación | Notas |
|---|---|---|---|
| `cyberpunk_2077` | **Activo** (`lazy = false`, `priority = 1000`) | `lua/cyberpunk_2077/`, `colors/cyberpunk_2077.lua` | Tema Cyberpunk transparente propio con resaltados dedicados por lenguaje. |
| `c_viper` | Opcional (comentado en `colorscheme.lua`) | `lua/c_viper/`, `colors/c_viper.lua` | Tema oscuro púrpura/neón con módulos Treesitter/LSP (`tests/c_viper_spec.lua`). |
| `baiken` | Opcional (comentado en `colorscheme.lua`) | `lua/baiken/`, `colors/baiken.lua` | Tema local personalizado (`transparent = false` por defecto). |

### Plugins de temas externos (21 especificaciones activas)

| Plugin (nombre en `lazy.nvim`) | Repositorio | Descripción |
|---|---|---|
| `aether` | `omacom/aether.nvim` (`v3`) | Tema activo gestionado por Omarchy en `lua/plugins/theme.lua`. |
| `aether.nvim` | `bjarneo/aether.nvim` | Entrada upstream de Aether en `lua/plugins/all-themes.lua`. |
| `ashen.nvim` | `ficcdaf/ashen.nvim` | Paleta oscura de tonos carbón y brasa cálida. |
| `bamboo.nvim` | `ribru17/bamboo.nvim` | Paleta botánica oscura de bajo contraste y tonos verdes cálidos. |
| `catppuccin` | `catppuccin/nvim` | Familia de temas pastel claros y oscuros (`mocha`, `macchiato`, `frappe`, `latte`). |
| `ethereal.nvim` | `bjarneo/ethereal.nvim` | Paleta oscura fría y atmosférica para temas de Omarchy. |
| `everforest-nvim` | `neanias/everforest-nvim` | Paleta bosque suave de tonos verdes descansados. |
| `flexoki-neovim` | `kepano/flexoki-neovim` | Paleta de alto contraste inspirada en tinta sobre papel. |
| `gruvbox.nvim` | `ellisonleao/gruvbox.nvim` | Esquema retro clásico de tonos cálidos y terrosos. |
| `hackerman.nvim` | `bjarneo/hackerman.nvim` | Tema oscuro de alto contraste con acentos verde neón. |
| `kanagawa.nvim` | `rebelot/kanagawa.nvim` | Tema inspirado en grabados japoneses (variantes oscuras y claras). |
| `lumon.nvim` | `omacom-io/lumon.nvim` | Tema minimalista de Omarchy inspirado en Severance. |
| `matteblack.nvim` | `tahayvr/matteblack.nvim` | Tema minimalista en negro mate profundo. |
| `miasma.nvim` | `OldJobobo/miasma.nvim` | Paleta oscura brumosa en tonos verde y gris bosque. |
| `monokai-pro.nvim` | `loctvl842/monokai-pro.nvim` | Tema oscuro Monokai Pro con múltiples filtros. |
| `nightfox.nvim` | `EdenEast/nightfox.nvim` | Colección personalizable (`nightfox`, `duskfox`, `carbonfox`, etc.). |
| `retro-82.nvim` | `OldJobobo/retro-82.nvim` | Tema oscuro con estética retro synth de los años 80. |
| `rose-pine` | `rose-pine/neovim` | Paletas oscuras y claras en tonos pino y rosa apagado. |
| `tokyonight.nvim` | `folke/tokyonight.nvim` | Familia de temas azul-violeta (respaldo por defecto de LazyVim). |
| `vantablack.nvim` | `bjarneo/vantablack.nvim` | Tema ultraoscuro de negro puro y alto contraste. |
| `white.nvim` | `bjarneo/white.nvim` | Tema claro minimalista de fondo luminoso. |

---

## Dependencias externas e instalación

`lazy.nvim` solo instala plugins de Neovim. Los programas externos detallados a continuación viven fuera de este repositorio y deben instalarse en el sistema operativo (consulta también [doc/external-dependencies.md](doc/external-dependencies.md)).

### 1. Requisitos base del sistema

- **Neovim `>= 0.10`** (`vim.uv`, `vim.fs.joinpath`, `vim.system`; probado en `0.12.6`).
- **`git`** (clonación de plugins, `gitsigns.nvim` y estado Git de `projects`).
- **Nerd Font** (iconos en Lualine, Oil, Dashboard, Incline y Triforce).
- **Compilador de C (`gcc` o `clang`) + `tree-sitter` CLI** (compilación de parsers de Treesitter).
- **Node.js y npm/pnpm** (necesarios para servidores LSP de TypeScript/ESLint/Astro/Tailwind, `prettier`, `js-debug-adapter` y `markdown-preview.nvim`).

### 2. Requeridos para la navegación con `f:st` (`<leader>fo` / `<leader>fO`)

`lua/config/toolcheck.lua` comprueba estos tres binarios una vez por sesión al iniciar Neovim y muestra una advertencia si falta alguno (sin romper el resto del editor):

| Binario | Función |
|---|---|
| `fs` | Interfaz TUI `f:st` (`<leader>fo` / `<leader>fO`). |
| `fd` | Motor usado por `fs` para buscar archivos (`:fd`). |
| `rg` (`ripgrep`) | Motor usado por `fs` para buscar contenido (`:rg`), y por `grug-far.nvim`, `nvim-rip-substitute` y `snacks.picker`. |

**Instalación:**

```sh
# 1. Instalar fs (elige un método)
yay -S fist-bin                                                                      # Arch / Omarchy (AUR)
cargo install fist                                                                   # Cargo
brew install Squirreljetpack/tap/fist                                                # macOS / Homebrew
npm install -g @squirreljetpack/fist                                                 # npm
curl -fsSL https://raw.githubusercontent.com/Squirreljetpack/fist/main/install.sh | sh

# 2. Instalar fd y ripgrep
sudo pacman -S fd ripgrep           # Arch / Omarchy
sudo apt install fd-find ripgrep    # Debian / Ubuntu (luego crea el enlace: ln -s $(command -v fdfind) ~/.local/bin/fd)
brew install fd ripgrep             # macOS
```

**Verificación:**

```sh
fs --version        # debe mostrar "fist <versión>"
fs :tool check      # dentro de fs: informa qué utilidades opcionales detecta
```

Después, dentro de Neovim: pulsa `<leader>fo`, abre un archivo con `Enter` (se abrirá en el buffer actual) y prueba `<C-t>` para cerrar la ventana flotante.

### 3. Herramientas locales gestionadas por Mason

Ejecuta `:Mason` tras el primer arranque para instalar los servidores, formateadores y adaptadores DAP en `~/.local/share/nvim/mason`:

- **LSPs:** `vtsls`, `eslint-lsp`, `biome`, `astro-language-server`, `tailwindcss-language-server`, `json-lsp`, `taplo`, `marksman`, `lua-language-server`.
- **Formateadores:** `prettier`, `stylua` (y `biome` si no está instalado por proyecto).
- **Adaptadores DAP:** `js-debug-adapter` (depuración JS/TS), `codelldb` (depuración Rust).

### 4. Herramientas externas opcionales (por funcionalidad)

| Herramienta | Funcionalidad habilitada | Cómo configurarla / verificarla |
|---|---|---|
| `bat`, `eza`, `mm`, `kreuzberg`, `mediainfo` | Previsualización con resaltado, listados con iconos, coincidencia difusa, extracción de texto en documentos y metadatos multimedia en `f:st`. | Instálalas con tu gestor de paquetes (`pacman -S bat eza mediainfo`) y verifica con `fs :tool check`. |
| `wakatime-cli` | Indicador de tiempo diario en Lualine (`lua/plugins/lualine.lua`) y métricas de `vim-wakatime`. | Instala `wakatime-cli` en tu `PATH` y configura tu API key en `~/.wakatime.cfg`; prueba con `wakatime-cli --today`. |
| `mpv` | Sonido de alerta en descansos (`ringtone/phone.mp3`) de `lua/lib/pomodoro.lua`. | Instala `mpv` (`pacman -S mpv` / `brew install mpv`). |
| `wl-clipboard` (`wl-copy`, `wl-paste`) + `tmux` | Soporte de portapapeles Wayland/remoto en `lua/config/remote_clipboard.lua`. | Instala `wl-clipboard` y `tmux` (`pacman -S wl-clipboard tmux`); comprueba con `command -v wl-copy wl-paste`. |
| `rustup` / `cargo` / `rust-analyzer` | LSP de Rust, formateo, acciones de Cargo y verificación de crates (`rustaceanvim`, `crates.nvim`). | Instala vía `rustup` (`rustup component add rust-analyzer clippy rustfmt`). |
| Cuenta de GitHub Copilot | Autocompletado con IA (`ai.copilot-native`). | Autentícate dentro de Neovim con `:Copilot auth` o mediante el flujo nativo de Copilot. |

---

## Posibles mejoras y hoja de ruta

Puntos concretos de mejora y limpieza detectados sobre el estado actual del repositorio:

1. **Higiene de atajos y código Lua (`lua/config/keymaps.lua`, `lua/plugins/dap.lua`):**
   - Eliminar los atajos huérfanos `:Shades` (`<leader>ms`) y `:Huefy` (`<leader>mh`) en `lua/config/keymaps.lua`: `nvzone/minty` no está instalado y `<leader>ms` colisiona con `StickyNotePicker` en `lua/plugins/stickynotes.lua`.
   - Convertir las funciones globales `PathCopy()` y `SaveFile()` de `lua/config/keymaps.lua` en funciones `local` pasadas directamente a `vim.keymap.set`.
   - Actualizar el comentario desfasado en `lua/plugins/dap.lua` (que aún menciona `<leader>ds` ocupado en `keymaps.lua`) y decidir si se restaura `<leader>ds` para `dap.session()`.
2. **Limpieza de plugins y temas:**
   - Eliminar la entrada duplicada `bjarneo/aether.nvim` de `lua/plugins/all-themes.lua` para que solo `omacom/aether.nvim` (`lua/plugins/theme.lua`) gestione `aether`.
   - Reconciliar `lua/plugins/colorscheme.lua` (`cyberpunk_2077` con `lazy = false`) con `lua/plugins/theme.lua` de Omarchy para que ambos no compitan durante el arranque.
   - Decidir si conviene consolidar los plugins solapados de Markdown (`render-markdown.nvim`, `markdown-preview.nvim`, `md-render.nvim`) y de notas/tareas (`Sticky-Notes-for-Nvim-` frente a las notas/TODOs de `projects`).
   - Eliminar el respaldo residual `lua/config/remote_clipboard.lua.bak.JBQq5k`, retirar si ya no se necesitan los archivos deshabilitados (`lua/plugins/sidekick.lua`, `lua/plugins/summon.lua`) y ejecutar `:Lazy clean` para limpiar plugins removidos.
3. **Portabilidad y automatización:**
   - Condicionar las integraciones de Omarchy (`theme.lua`, `omarchy-theme-hotreload.lua`, `transparency.lua`, `remote_clipboard.lua`) mediante detección de entorno (por ejemplo verificando `~/.local/state/omarchy/current/theme/neovim.lua`) para que el mismo repositorio funcione sin cambios manuales fuera de Omarchy.
   - Añadir una lista explícita `ensure_installed` (con `mason-tool-installer.nvim` o `mason.nvim`) para automatizar la instalación de LSPs, formateadores y adaptadores DAP en equipos nuevos.
   - Crear un script único de pruebas/formato (y flujo de CI opcional) que ejecute `tests/*_spec.lua`, `projects/tests/run.sh` y `stylua --check`.
   - Retirar `plugin/snacks-image-fix.lua` cuando `snacks.nvim` corrija upstream el borrado por ID real de placement y el reinicio de `self.sent = false`.
