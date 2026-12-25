[← README](../README.md)

# Code navigation

[Call graph](#call-graph) · [Follow](#follow-the-cursor) ·
[Macro values](#macro-values) · [Zephyr Devicetree](#zephyr-devicetree)

## Call graph

Place the cursor on a function name in Normal mode. Choose a view based on
what you want to find.

| Keys or command | Result |
|---|---|
| `Space c g` or `:CallGraphView` | Show callers and callees in a reusable right pane |
| `g a i` | Pick an incoming call site with Snacks |
| `g a o` | Pick an outgoing callee definition with Snacks |
| `:CallGraphView incoming` | Show callers only |
| `:CallGraphView outgoing` | Show callees only |

The tree uses Neovim's language server (clangd for C/C++). It works over SSH
and tmux without image support or generated graph files. Opening another
symbol reuses the pane in the current tab. You can also
[open a terminal below it](terminal.md#work-beside-the-call-graph).

### Read a row

Move between rows to preview the highlighted source location in the editor.
Press **Enter** to open that exact location.

| Row | Preview and Enter |
|---|---|
| Incoming | The call or reference site in the caller, marked `call` |
| Outgoing | The callee definition, marked `def`. Use `gs` to see where the parent calls it |
| Section header | Enter expands or collapses the section |

Incoming calls have one row per distinct site, even at different columns on
the same line. An ordinal such as `(2/2)` identifies repeated sites. If the
server supplies no site, the tree falls back to the symbol location.
Narrow panes keep the line number and shorten the name.

A row marked `[variable]` can be a reference from a callback registration.
For example, Zephyr's `SYS_INIT` creates an initializer with a function pointer.

### Navigate the pane

| Keys | Action |
|---|---|
| `Tab` / `Shift+Tab` | Move between actionable rows |
| `l` / Right | Expand a branch or follow a reference |
| `h` / Left | Collapse a branch or move to its parent |
| `gd` | Open the selected definition |
| `gs` | Choose a call site for the selected relation |
| `K` | Show full paths, sites and request details |
| `Ctrl+w p` | Switch back to the previous window |
| `f` | Pin the current view or resume Follow |
| `r` | Clear cached results and refresh the current symbol |
| `q` | Close the tree and undo an unconfirmed preview |

Closing the tree keeps navigation confirmed with Enter, `gd` or `gs`.
Rapid movement skips intermediate previews. A preview never reopens a closed
editor pane, but explicit navigation can.

### Understand branch markers

| Marker | Meaning and next step |
|---|---|
| `[+]` | Children have not loaded. Press `l` to request them |
| `[loading]` | The request is pending |
| `[no callers found]` | Incoming — the index found no functions calling this one. Press `r` after indexing |
| `[no callees found]` | Outgoing — the index found no functions called by this one. Press `r` after indexing |
| `[retry]` | The request failed. Press `l` to retry |
| `[unsupported]` | The language server lacks this direction |
| `[cycle]` / `[shared]` / `↖` | Recursion or an earlier occurrence. Press `l` to follow it |
| `[limit]` | The tree reached its budget. Open a smaller tree at the branch of interest |

Only the first level loads initially. Each tree allows 40 symbols and 120
relations, with two concurrent requests and a 10-second timeout per request.
Use `:CallGraphCancel` to stop pending work and expand a branch to resume.
Cached branches and resizing require no new hierarchy requests.

If files have changed, the tree blocks stale jumps until a successful
refresh. Press **r** to reload the first level after editing or indexing.

## Follow the cursor

New panes start with **Follow ON**. Click a symbol or move the cursor in
Normal mode and pause for 250 ms. Inside function `A`, consider `B(arg)`.

| Cursor position | Pane content |
|---|---|
| Name `B` | Call tree for B if the language server resolves the call |
| Recognized variable or macro `arg` | Static symbol details |
| Parentheses or blank space inside A | Call tree for A |
| Outside a function with no recognized symbol | Previous view |

Follow requires document symbols and call hierarchy. Symbol details require
hover support. Previewing a row preserves the tree root. Press **f** to pin
the pane while reading a different part of the file.

Follow caches symbols for up to eight buffers and up to 32 value results
by occurrence. It checks source and definition changes before reuse.
Moving to another function cancels pending work. Follow resumes on returning
to Normal mode or when an LSP attaches. Temporary empty replies and failed
requests receive up to two retries.

## Inspect structs

In C or C++, press **Space c g** on a type, parameter, variable or field
with clangd attached. Follow uses the same pane. For example, in
`sem->count`, select `sem` to see the parameter and its type, or `count`
to highlight the member in its parent struct. Select a function name to
return to its call tree.

| Key | Action |
|---|---|
| `Enter` on a member | Jump to its declaration, including expandable members |
| `l` / `Right` | Load a nested type or expand a section |
| `h` / `Left` | Collapse or move to the parent |
| `Tab` / `Shift-Tab` | Move between links and sections |
| `K` | Show the full path for a link |
| `r` | Resolve the type and reload its first level |

The pane uses clangd's definitions and document symbols for the selected
build. It follows typedefs, lists union fields and enum constants, and
shows function pointer signatures. A direct initializer call on the
declaration line links to its definition when clangd resolves it.
Expand **REFERENCES** for up to 100 uses of the selected symbol or
**DETAILS** for the original hover text.

Headers may load in hidden buffers. Members and layout depend on what
clangd reports. An expandable typedef can resolve to a scalar. When a
type is ambiguous or unavailable, the pane keeps the hover information.
Initializers show source expressions. Runtime values require a debugger.

## Macro values

Press **Space c g** on a macro, constant, enum member or variable. For C/C++,
clangd can show its type, initializer, definition, expansion or evaluated
value. These are static details. For a macro with arguments, select a use
to see its expansion with those arguments.

Press **Enter** or **gd** to open the definition. Choose a location if several
are available. If there is no definition, the selected occurrence remains
the source target.

### Zephyr CONFIG options

Place the cursor on a `CONFIG_*` macro and press **Space c g**, or move
to it with Follow enabled. The same pane shows the build setting and its
source. Use **Tab** to select a linked path and **Enter** to open that
line. **gd** still opens the C macro definition.

| Display | Interpretation |
|---|---|
| `VALUE` | clangd's value or a literal from the macro definition, including decimal or hex |
| `KCONFIG` | Saved setting when it differs from the C value or hover has no value |
| `BUILD` | Path to the active build's `zephyr/.config` |
| `ORIGIN` | Assignment, default, select or imply location recorded by the build |
| `KCONFIG DEFINITION` / `KCONFIG DEFAULT` | Declaration or additional default with its source clauses |
| `Not set (n)` | The build explicitly disables the option |
| `Unavailable` | No value was found. A numeric zero appears as `0` |

The inspector resolves the nearest `compile_commands.json` and reads
`zephyr/.config` beside it. It uses `zephyr/.config-trace.json` for the
origin and indexes files listed in `zephyr/kconfig/sources.txt` in the
background. Older builds may lack these files. Missing details are omitted.

Up to eight declarations show literal defaults, ranges, direct dependencies,
enclosing file-local conditions and help where available. Conditions are
shown as written. Use the saved setting to check the effective value.
Reconfigure the build after editing configuration files and press **r**
in the pane to rebuild the index.

## Zephyr Devicetree

### Inspect a device

In C/C++, press **Space c g** on a macro or move there with Follow enabled.
The same pane switches between functions, Kconfig, devices and initialization.

| Cursor | Pane |
|---|---|
| `DT_NODELABEL(uart0)`, `DT_ALIAS(...)`, `DT_CHOSEN(...)` | Node, status, compatible strings, addresses and IRQs |
| `DEVICE_DT_GET(...)`, `DT_DRV_INST(0)` | The referenced device and linked files |
| `DT_PROP(..., current_speed)`, `DT_REG_ADDR(...)`, `DT_IRQN(...)` | Device with the requested property highlighted |
| `DEVICE_DT_INST_DEFINE(...)`, `DEVICE_DT_DEFINE(...)` | Init function, level, priority, data, config, API and linked device when resolved |
| `SYS_INIT(...)`, `SYS_INIT_NAMED(...)` | System init function, level and priority |

Use **Tab** and **Shift-Tab** to move between links and sections. **Enter**
opens a link in the editor or toggles a section. **l** expands and **h**
collapses. **K** shows the link path. Press **f** to pin the pane and
**r** to reload the build and driver index.

Choose a build with **Space z b** for board-specific results. The pane
reads addresses and IRQs from the generated header. **SOURCE** lists files
identified by generated DTS comments, so earlier overrides can be absent.
**BINDING** opens the YAML file. Without generated data, the pane lists
up to 20 source candidates for supported expressions.

The driver lookup runs in the background on first use. It checks C/C++
files in the compilation database for a matching `DT_DRV_COMPAT` and
registration. Expand **INITIALIZATION** for a unique match. Ambiguous
matches appear as candidates. A foreach wrapper with several enabled
instances lists each instance separately. These are static source matches.
Conditional compilation and custom macro wrappers can limit resolution.

### Jump to a node

`Space d t` remains an alias for `Space z d` when `nvim-dap` is absent.

In C/C++, place the cursor on an expression such as `DT_NODELABEL(uart0)`
or `DT_PROP(DT_NODELABEL(uart0), current_speed)` and press **Space z d**.

| Available files | Result |
|---|---|
| `zephyr.dts` and `devicetree_generated.h` | Opens the generated node or property. A `west build --cmake-only` configuration is sufficient |
| Source files only | Lists candidate declarations and overrides in `.dts`, `.dtsi` and `.overlay` files |

Source candidates require selection, even when only one matches. Board
selection, overlay order and instance numbers remain unresolved. The search
covers the project plus `dts/` and `boards/` under `ZEPHYR_BASE`. It also
recognizes a conventional `<west-workspace>/zephyr` checkout through `.west`.

### Choose a build

Press **Space z b** from a source file to list builds under the project,
including hidden and ignored directories. The picker shows the board, SoC and
application when available. An asterisk marks the current build.
Candidates require a compilation database, `zephyr/.config` and both
generated Devicetree files.

Selecting a different build creates or updates the project's
`compile_commands.json` symlink and restarts clangd clients rooted there.
This selection persists across sessions. The picker leaves regular files
untouched. Clear any manual `vim.g.zephyr_build_dir` override first.

For **Space z d** alone, the helper checks the following locations in order.

1. The directory set in `vim.g.zephyr_build_dir`.
2. A suitable `compile_commands.json` symlink.
3. Background discovery in the project, including hidden and ignored
   directories of any name. Choose a build if several match.

To select a build explicitly, point to the directory containing `zephyr/`.
Use an absolute path or a path relative to the project root.

```vim
:lua vim.g.zephyr_build_dir = "build"
```

The manual override lasts for the session. To return to discovery, clear the
setting, check the symlink and refresh before pressing **Space z d** again.

```vim
:lua vim.g.zephyr_build_dir = nil
:ZephyrDtsRefresh
```

Refresh also clears cached indexes. Rebuilds and buffer edits invalidate
affected entries. Empty discovery results expire after two seconds.
Searches run on demand and discard results if the source context changes.

## Maintenance

The [Snacks spec](../config/nvim/lua/plugins/snacks.lua) and
[plugin lockfile](../config/nvim/lazy-lock.json) pin v2.32.0 for `gai`
and `gao`. Test both mappings before updating the pins together.
