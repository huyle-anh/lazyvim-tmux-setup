# Verification

`python3 -m unittest discover -s tests -v` checks backup/restore, idempotence,
relocation to a different user with XDG paths containing spaces, rollback after
plugin-restore failure and rejection of corrupt downloads.

The setup is also validated in a temporary HOME using the pinned Linux x86_64
Neovim/Node binaries and plugin restore. Existing user configuration is not
modified by that verification. ARM64 assets are pinned but not executed on the
x86_64 verification host. Apt package installation is not run on the working
machine; those packages are already installed there.

Completed validation on Linux x86_64:

- Installer unit tests and the optional real tmux/PTY integration test passed.
- Pinned Neovim, Node and Tree-sitter CLI downloaded and verified by SHA-256.
- All plugins checked out at the expected lockfile commits.
- Mason tool and Tree-sitter parser setup completed without startup configuration errors.
- Actual Neovim TUI smoke: Ctrl+/, fresh Bash with an existing session, explicit
  attach, hide/show preserving the same terminal channel, detach and shell exit.
- No Windows IME support module was included.

Tests use temporary HOME, XDG and socket namespaces. They do not replace the
working user's configuration or detach their tmux clients.

`RUN_OCTO_TESTS=1` checks the complete pinned LazyVim/Octo integration after
plugins have been installed. `OCTO_TEST_PLUGIN_DIR` can select the source
plugin directory. Tests extract the lockfile revisions into an isolated HOME
and use a local-only `gh` fixture: no credentials, network requests or posted
reviews are involved. They verify lazy loading, Space g p, the actual Snacks
PR provider/CLI request, mini.icons and a two-sided review layout with comment
keymaps. The suite checks which-key groups, the Git stash shortcut before
and after Octo loads, pane-local review aliases, Visual selections and
file panel navigation. Issue creation checks cover missing, null, empty
and existing template lists and reject repository access errors. A local GitHub simulation starts
with zero Issues, accepts exactly one fixture creation request and verifies
that Issue #1 opens in an editable Octo buffer. CI enables this check after
the full installer.
The PR picker also verifies local account lookup and fallback for missing
settings, token-based authentication and dynamic `gh_env` providers.
Real Snacks picker tests cover 205-item PR/Issue lists, visible counts/key hints,
empty/local-filter results, loading more without clearing the filter, server
search, transient failure/retry, invalid responses/cursors, and ignoring late
responses after closing or changing search. Each action requests one page.

The same isolated integration also checks Diffview+: no startup load, existing
Snacks keymaps, mini.icons, real Git working-tree and merge-base diffs, file
history with spaces in its path, and preserving source buffers and local edits.
The tests check blank filler rows, pane colors after a theme change and
restoration of the editor's window options when Diffview closes.
The PR/MR test redirects GitHub and GitLab remotes to a local fixture,
checks all three comparisons, and simulates an authentication prompt
to exercise the terminal retry without credentials. It also checks
in-place refresh after new commits, a forced ref rewind, an unchanged
head and a failed fetch, plus file selection and keymap restoration.
A real rebase conflict checks the three revisions above the file panel
and editable result, resizing, switching between conflicted and ordinary
files and keeping the index unmerged after saving. Space h toggles the
file panel in diffs, conflicts and file history.
It also checks Snacks incoming/outgoing calls with delayed and empty LSP
responses, ensuring both request stages complete without leaving a pending finder.

Native call tree checks use Neovim alone with a local LSP fixture. They cover
both directions in one pane, first-level loading, fetching branches on demand,
cached folds, cycles/shared functions, node/edge bounds, at most two concurrent
requests, unsupported capabilities, retry, cancellation, timeout and late results.
Navigation covers unopened source files, `Ctrl-w p` preserving branch state,
recreating a closed code pane, narrow panes and resizing without LSP queries.
Opening another root reuses the existing tree pane, disposes the previous model
and ignores its late replies. Checks include another source window, duplicate
tree windows and repeated roots with real clangd.
Symbol inspection uses the same pane for macros, constants, enum members and
variables. A real clangd fixture checks values and expansions at macro uses,
function-like macros, aliases expanding to functions, string macros, static
initializers, refresh after edits and returning to a function tree. LSP fixtures
cover hover-only servers, Markdown/plaintext/MarkedString content, bounded text,
missing or multiple definitions, source movement, cancellation and rejecting
stale hover/definition replies. Initializers are explicitly identified as static.
Zephyr fixtures check CONFIG_ literals, explicitly disabled and missing options,
and reloading the build settings after a change to zephyr/.config.
The same pane also verifies Kconfig defaults, ranges, conditions, help,
and jumps to the exact assignment and declaration lines.
The Zephyr pane fixture checks device properties, board and binding links,
driver candidates, registration priorities, Follow, refresh, disabled nodes,
multiple instances and source lookup without a build.
The clangd struct fixture checks Follow into a hidden header, anonymous
typedefs, member highlighting and jumps, inactive fields, function pointers,
cycles, initializer links, union and enum members, and reference cancellation.
Real clangd checks Follow across definitions, macro invocations, constants,
variables and the enclosing function, including position-specific caching,
invalidation on edits, stable editor focus and Enter navigation.
Follow checks cover automatic activation on opening a tree, pinning, lazy module loading, 250 ms idle
debounce, switching between a callee name and the enclosing function,
switching while a previous branch is loading, stable pane/buffer updates,
same-function reuse and edited/per-buffer symbol caches. They reject preview
feedback loops and late results after pinning, Insert mode or closure, keep
the previous tree on background failure, and ignore unrelated buffer events.
Synchronous symbol replies cannot leave completed requests pending. Real clangd
also verifies Follow's editor focus/cursor and resuming after Insert mode edits.
Real Visual/Normal and command-line/Normal transitions must resume Follow
without cursor movement, including a reply arriving while in Visual mode.
Temporary empty symbol results and rejected requests recover with bounded
retries; a late LSP attachment resumes after the retry budget is exhausted.
The configured LazyVim/Snacks integration repeats the command-line transition
with real clangd and checks that source focus is preserved.
Cursor previews keep focus in the tree, show incoming call sites versus outgoing
definitions, fall back when sites are absent, and coalesce rapid movement.
The file/line annotations match each preview target and identify call sites
versus definitions, including the missing-site fallback.
Pending previews cannot interrupt the source pane, use stale positions, survive
tree closure or recreate a closed code pane. A real clangd macro fixture also
checks the incoming preview's file, line and UTF-16 column.
The configured integration compares each preview and Enter destination
against Snacks gai/gao, including two macro uses on one line. Branches load
with l or Right. Tests cover returning from previews with q, cleanup of
highlights, tab-local cancellation and cursor movement during preparation.
A separate temporary C project checks lazy expansion against real Mason clangd.
Accuracy checks reject outdated positions after edits in the original file,
callers, newly loaded buffers and on-disk files, including edits/deletions while
discovery or refresh is pending. They cover refreshing incomplete results,
moved root symbols, budget resets, failed/cancelled refreshes and late
picker callbacks. Call sites retain their relation's URI and repeated locations;
initializer variables have distinct labels. A real multi-file clangd fixture
checks header declarations versus definitions, macro aliases, UTF-16 positions,
callback registrations and refresh after edits. With installed Mason clangd,
the isolated Snacks integration also runs LazyVim's actual `gai`/`gao` callbacks
through picker confirmation and verifies their final source positions.
Startup checks ensure the model, tree and image modules stay unloaded until used;
the call tree does not require Snacks, Graphviz or a graph plugin.

Devicetree navigation checks use real Neovim/ripgrep and temporary source and
generated files. They cover nested/multiline macros, arbitrary/ignored build
paths, remembered project selections, negative-cache expiry, refresh and
compile database links. The build picker checks cancellation, changing
the active symlink and preserving an existing regular file.
Warm navigation must avoid re-reading generated files;
header-only rebuilds, DTS line changes and unsaved C/DTS buffers invalidate
the right data. Source candidates cover labels, aliases, chosen, compatible,
external Zephyr roots and missing generated files. Delayed/out-of-order process
results and rebuilds during selection must not steal focus or use stale data.
Startup checks ensure the module and file discovery stay unloaded until needed.

Editor isolation regression coverage:

- Parent Neovim/editor variables are absent in the initial terminal shell.
- New panes discard stale editor variables held in server/session environments.
- Git can choose its configured Vim editor without inherited remote-editor overrides.
- `RUN_NVIM_TESTS=1` runs Git and Vim inside tmux and a real Snacks/Neovim TUI.
  It sends repeated Esc followed by `:wq`, verifies a synthetic test commit,
  and checks that the outer Neovim remains in terminal-input mode. The test
  requires Vim, tmux, Neovim and a Snacks checkout; `SNACKS_TEST_DIR` can override
  the default checkout path under the current user's Neovim data directory.
- Nested Neovim checks send Space t t through an outer Snacks terminal
  and tmux. They verify inner terminal hide/show, call graph docking with a
  synthetic model, unchanged shell channels and editor size, and Ctrl+/
  controlling the outer terminal before and after the inner editor exits.

Prefix integration checks include double-backtick window switching across three
windows, session isolation, Tab session switching and prefix + Esc sending a
literal backtick to the shell. Double backtick also returns to the preceding
window after Ctrl+/ reopens window 1. An update regression keeps a server alive
with the legacy session binding, reruns setup, then reloads via prefix + r and
verifies window switching and unchanged pane PIDs.

F6 fullscreen checks use real Neovim windows and tmux: resize/restore, resizing
the editor while fullscreen, Ctrl+/ hide/show retention, unchanged terminal
channel/session, independent terminal geometry and bottom-split restoration.
Call graph checks cover new and reused terminals below the graph, unchanged
editor dimensions, manual resizing, tab isolation and closing the graph
while the terminal is fullscreen.
Ctrl+/ reopening selects window 1 only in the attached terminal's session;
hiding keeps its current window, unrelated sessions remain unchanged, missing
window 1 is tolerated and a detached shell is never attached automatically.

Clipboard regression tests cover stale DISPLAY fallback through known tmux
servers, unchanged selection bytes on retry, timeouts, read-only checks and
actionable errors when no display works and visible tmux failure messages.
Those unit tests use mocked X11/tmux commands.

`RUN_TMUX_TESTS=1` also sends real mouse press/drag/release events through a
tmux PTY in vi and emacs copy modes. `RUN_NVIM_TESTS=1` verifies mouse release
in a real Neovim TUI, both directly in a terminal and through nested tmux.
Editor checks also cover call tree names and macro definitions in the
read-only graph pane, code, Markdown and text files, Unicode and multiline
selections. Plain clicks and keyboard yanks must not invoke the mouse-copy
helper, and copying must preserve file contents and leave the editor in Normal mode.
These mouse tests capture the selection with a fake xclip executable and verify
that input resumes; they do not change the working clipboard. They do not
verify the local Windows/X11 server clipboard integration or Ctrl+V.

Starship verification:

- The default installer tests cover the flat release archive layout and
  backup/restore of the prompt configuration and executable link.
- `RUN_STARSHIP_TESTS=1` enables real prompt rendering and Bash initialization
  tests. Set `STARSHIP_TEST_BINARY=/path/to/starship` if it is not on PATH.
  Checks include fast/full switching, disabled status/metrics in fast mode,
  Git status and staged/unstaged line counts in full mode, commit hashes on
  branches and detached HEAD, Nerd Font symbols, success/error colors and
  hidden command duration. Identity selection is checked inside/outside tmux over
  local/SSH environments, with tool modules hidden. XDG paths with spaces and
  repeated Bash activation without duplicate prompt hooks are also covered.
  Switching modes preserves hooks and the selection survives repeated sourcing
  and child shells. Invalid selections and missing profile files preserve the
  active mode. Both profiles and the Bash selector participate in backup/restore.
- Starship 1.28.0 release checksums were verified for Linux x86_64 and ARM64.
  The x86_64 executable was run; the ARM64 executable was not run.

Session startup summaries are checked for one-time output, repeated sourcing,
empty-server notices, noninteractive shells, redirected output and suppression
inside tmux. Normal shells list only the outer server and LazyVim lists only
its dedicated server. Tests ensure that an empty server does not fall back to
the other server. These cases are also checked with real tmux servers and PTYs.

`RUN_ZOXIDE_TESTS=1` enables real zoxide/Bash integration checks. It requires
zoxide, fzf and Starship; `ZOXIDE_TEST_BINARY` can select a zoxide executable.
Tests use temporary HOME/XDG paths and an isolated navigation database to check
directory learning, `z` jumps, real fzf selection/cancellation through `zi`,
noninteractive shells and repeated sourcing alongside Starship. Activation is
checked in normal, tmux and LazyVim terminal environments. CI enables these
tests after installing the pinned tools. With the managed ble.sh installed,
a terminal test also checks inline suggestions, local Tab completion and
double-Tab history selection. Set `BLESH_TEST_DIR` to test another copy.

Session tables are checked for long and wide-character names, right-aligned
window counts, attached/detached labels and no extra blank lines.

Dependency installation checks cover the configured LSP-to-Mason mapping,
disabled/unmanaged servers, duplicate packages, failed installs, missing binary
links and parser ABI failures. Setup fails and restores configuration when the
dependency report is missing. Bootstrap tests keep all lockfile pins active
across incremental imports without forcing those pins during normal startup.
Doctor tests cover missing commands, missing/corrupt reports, dangling Mason
executables, fd/fdfind fallback and incompatible parsers.

The `Fresh Ubuntu setup` workflow installs from scratch in an Ubuntu 24.04
container as an unprivileged user with sudo. It runs the full installer,
doctor and the real Neovim/tmux tests. Docker is needed only on the CI runner,
not on a machine using this setup. ARM64 execution is not covered by this job.

`RUN_LSP_TESTS=1` additionally opens temporary C, CMake, JSON, Lua, Markdown
and TOML projects and waits for each configured language server to initialize.
This requires full setup to have completed for the current HOME. It uses the
pinned plugin configuration, disables Copilot for the test and does not need
Copilot authentication. The Ubuntu CI job enables this integration check.

Integration teardown waits for private tmux pane shells and background jobs
to exit before deleting temporary HOME directories. A delayed history-writer
regression covers the cleanup race; remaining private test processes are
terminated after a bounded grace period. No live user servers are targeted.

Terminal search tests use real ripgrep on an isolated Git repository to check
ignored/hidden files, literal smart-case searches and filenames with spaces,
quotes, colons and Unicode. A fake editor records the selected file/line and
checks the default nvim editor, an explicit Vim override and isolation from
parent Neovim variables. When fzf and bat are installed,
tests also exercise actual PTY selection, live search reloads, shell quoting
and colored previews. The installer checks required search packages and doctor
reports missing fzf or bat/batcat.
The search UI is checked with pinned fzf 0.76.0; compatibility was also verified
with fzf 0.29. Both release archives (x86_64/ARM64) were checked against official
SHA-256 checksums; only the x86_64 executable was run.
Scoped searches cover directory paths containing spaces, quotes, colons and
Unicode, plus invalid-directory errors. Whole-word tests verify underscore
boundaries, smart case, explicit case-insensitive matching and persistence of
the scope, word and case modes during live
fzf reloads.
