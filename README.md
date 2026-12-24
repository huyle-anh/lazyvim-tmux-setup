# LazyVim + tmux + Starship

## Installation

The entry point is `./setup.sh`. After cloning, one full run installs the
Linux editor environment. Then reload Bash as shown below. Client fonts,
GitHub login and SSH/X11 configuration are separate one-time steps.

### 1. Prepare the machine

Use Ubuntu 24.04+, Bash, internet access and an account with sudo access.
CI targets x86_64; ARM64 binaries are provided but end-to-end ARM64 installation
is not yet validated. Run these commands on the machine where Neovim will run:

```bash
sudo apt-get update
sudo apt-get install -y git ca-certificates
```

If sudo is missing, an administrator must run the following **as root**,
replacing `your-user` with your Linux account. Log out and back in afterward:

```bash
apt-get update
apt-get install -y sudo git ca-certificates
usermod -aG sudo your-user
```

On Windows without Ubuntu installed, first run this in **administrator
PowerShell**, restart if prompted, and create your Linux username/password:

```powershell
wsl --install -d Ubuntu-24.04
```

Then run the Linux commands in the Ubuntu terminal. If Neovim will run on a
remote machine, SSH there and install this repository there instead.

### 2. Clone and install

Run as your **normal user**, without `sudo ./setup.sh`:

```bash
git clone https://github.com/huyle-anh/lazyvim-tmux-setup.git
cd lazyvim-tmux-setup
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
nvim
```

Setup installs system packages (including CMake, Ninja, Vim, compilers, Git,
ripgrep, fd-find, bat, xclip and xauth), pinned Neovim/Node/Tree-sitter/Starship/fzf/zoxide/gh
binaries, plugins, configured Mason tools/language servers and parsers.
It waits for dependency installation and verifies plugin commits against the
lockfile. Existing configuration is backed up; failed setup restores replaced
configuration. Downloading packages requires internet access.

Installing pinned binaries requires Python 3.12+, supplied by Ubuntu 24.04.
Setup installs Python if absent. Configuration-only updates with `--skip-tools`,
doctor and restore can also run with Python 3.10.

**Run `source ~/.bashrc` before starting Neovim, or open a new Bash shell.**
Restart any existing Neovim process to load updated configuration.
Docker is only used by CI to test a clean Ubuntu image; users do not need it.
Project SDKs, cross-compilers and RTOS workspaces are separate from this editor setup.

Snacks is pinned to v2.32.0 in the plugin spec and lockfile to keep `gai`/`gao`
call hierarchy working. Update both pins together after checking a newer release.

### Native ASCII call tree

Place the cursor on a function name and press **Space c g**. The tree shows the
current function, **INCOMING** (call sites), and **OUTGOING** (callee definitions)
in the same pane. It uses Neovim's LSP directly, including clangd for C/C++,
and works through Windows Terminal, WSL, SSH, tmux and nested Neovim terminals.
No image protocol or additional graph plugin is required.
Running **Space c g** for another function reuses the call tree pane in the
current tab. It replaces the old tree and cancels its pending work.

On a macro, `#define`, constant, enum member or variable, **Space c g** shows
the LSP's symbol details in the same pane instead. For C/C++, clangd can show
the type, initializer, macro definition, expansion and evaluated constant value
when available. At a macro's definition it may only provide its expression;
select a use of the macro to see the expansion for that use. These are static
values and initializers, not live runtime values. Long details wrap in the pane.
Press **gd** to open the definition (choose when several are returned), **r**
to refresh, and **Ctrl-w p** to return. If the LSP has no definition, the selected
occurrence remains the source target. Selecting a function restores the call
tree in that pane. Symbol inspection requires LSP hover support and stays
unloaded until requested.

For Zephyr `CONFIG_*` macros, **VALUE** shows the value reported by clangd
or a literal from the macro definition. If hover returns no information,
the pane looks for `zephyr/.config` beside the resolved path of the nearest
`compile_commands.json`. **KCONFIG** shows the saved setting and **BUILD**
identifies the file. An explicitly disabled option reads **Not set (n)**.
An unknown option reads **Unavailable**. A numeric zero stays **0**.

Each new pane starts with **Follow ON**. Click a symbol in the editor or
use **Ctrl-w p** to return to the editor. After 250 ms without movement
in Normal mode, Follow checks the cursor position. Inside A, placing the
cursor on the name B in `B(arg)` shows B when the LSP resolves the call.
For C/C++, moving onto a macro, constant, enum member or variable shows
the static information reported by clangd, including identifiers used as
arguments. This also works on a macro definition outside a function.
Moving onto parentheses or blank space inside A returns to its call tree.
Use **Enter** or **gd** in the details pane to open the definition.
Follow caches up to 32 value results by occurrence so different arguments
to a macro keep their own expansions. It checks the source and definition
files before reuse. Press **r** to clear cached values and query again.
Press **f** in the tree to pin it. Press **f** again to resume Follow.
Follow keeps the tree buffer and pane stable and loads only the first level
when the function changes. Pending branch requests for the previous function
do not block switching. Moving within the same name reuses the tree.

Follow requires an attached LSP with document symbols and call hierarchy.
Document symbols are cached by client, buffer and changedtick for up to eight
buffers. Editing invalidates that buffer's symbol cache. Insert mode, leaving
the editor, pinning and closing the tree cancel pending Follow work; late
responses cannot replace the tree. Previewing source from the tree does not
change its root. Returning to Normal mode or an LSP attaching to the active
buffer schedules Follow again, even if the cursor did not move. Temporary empty
symbol replies, rejected requests and background failures get at most two
additional attempts per cursor intent; empty replies are not cached. Outside a
function with no recognized symbol, the previous view stays visible without
interrupting editing. **r** still refreshes its
snapshot when clangd indexing has caught up.

Moving between rows previews and highlights the target in the code pane.
**Enter** opens that same location without fetching another level.

| Action | Keys |
|---|---|
| Open an incoming call site or outgoing definition | Enter |
| Expand a branch or follow a shared reference | l or Right |
| Collapse a branch or move to its parent | h or Left |
| Toggle a section | Enter on its header |
| Jump to the selected function definition | gd |
| Choose a call site for the selected relation | gs |
| Show full paths, sites and request details | K |
| Move between actionable rows | Tab or Shift-Tab |
| Return from the code pane | Ctrl-w p |
| Close and undo an unconfirmed preview | q |

Incoming calls have one row per distinct site, including calls on the same
line at different columns. An ordinal such as (2/2) distinguishes repeated
sites. The arrow ↖ links to the first row for the same caller for expansion.
When no site is available the tree falls back to the symbol location.
Outgoing rows open the target symbol. Use **gs** there to see the call in
the parent function. Only the first level loads initially. Expanding a cached
branch or resizing the pane makes no new hierarchy requests.

Preview skips intermediate rows during rapid movement and never recreates
a closed code pane. Explicit navigation can reopen it. **q** restores the
original view only while the preview still owns the code position. Once
you open a result with Enter, gd or gs, that navigation is kept.

`[+]` means not loaded, `[loading]` means pending, `[no results]` means the LSP
returned no results in this snapshot,
`[retry]` means a failed request (l retries), and `[unsupported]` means the
LSP lacks that direction. `[cycle]` marks recursion and `[shared]` links to a
function already shown in that section. **l** follows these references within
the tree; Enter opens their source. Enter on a section header expands/collapses it.
Source locations use a dim secondary column when space allows, matching the
automatic preview target: `call file:line` for an incoming call/reference site,
or `def file:line` for a definition or missing-site fallback. Narrow panes
keep the line number and shorten the symbol name. Long names fit
the pane without horizontal scrolling.
Non-function symbols carry labels such as `[variable]`: for example, Zephyr's
`SYS_INIT` creates an initializer containing a function pointer. These references
are useful for navigation but are not direct function calls.

Requests are asynchronous, with at most two in flight, a 10-second timeout per
request, and limits of 40 symbols and 120 relations per tree. `[limit]` marks
truncated branches. `:CallGraphCancel` cancels pending work; expand a branch to
resume. Closing the tree cancels its work, and delayed results cannot reopen it
or steal focus. Navigation checks changed buffers and files, including callers
that were unopened when the tree loaded, and blocks outdated source positions.
Press **r** in the tree to prepare the original symbol again and fetch a fresh
first level in both configured directions. Refresh tracks its position across
buffer edits and clears cached results and budgets. Use it after clangd finishes
indexing if results appear incomplete; no results does not prove there are no
calls. An unsuccessful or cancelled refresh keeps stale navigation blocked.
Use `:CallGraphView incoming` or `:CallGraphView outgoing` to show one direction;
`:CallGraphView` defaults to both. Graphviz export and the old plugin commands
are no longer configured, and this feature writes no generated files.

LazyVim's **g a i** opens incoming call sites in the Snacks picker; one caller
can appear several times when it calls the function at several locations.
**g a o** opens outgoing callee definitions. Both use the LSP's current index,
including macro aliases and references from callback registrations.

## One-time manual setup

### Nerd Font: on the computer displaying the terminal

For **Windows Terminal**, run in Windows PowerShell, outside WSL:

```powershell
winget install --exact --id DEVCOM.JetBrainsMonoNerdFont
```

If winget is unavailable, download [JetBrainsMono.zip](https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip),
extract it and right-click the `.ttf` files to **Install**. Close and reopen
Windows Terminal, then choose **Settings → Profiles → your Ubuntu profile →
Appearance → Font face → JetBrainsMono Nerd Font** (Mono variant if available)
and save. Set the font on the local Windows machine even when editing over SSH.
See the [font installer](https://github.com/DevelopersCommunity/wix-JetBrainsMonoNF)
and [Windows Terminal font settings](https://learn.microsoft.com/windows/terminal/customize-settings/profile-appearance#font-face).

For a **native Ubuntu desktop terminal**, install the font locally:

```bash
sudo apt-get install -y fontconfig curl unzip
font_dir=$(mktemp -d)
curl -fL https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip -o "$font_dir/JetBrainsMono.zip"
mkdir -p ~/.local/share/fonts/JetBrainsMono
unzip -o "$font_dir/JetBrainsMono.zip" -d ~/.local/share/fonts/JetBrainsMono
fc-cache -f
```

Select JetBrainsMono Nerd Font in that terminal application's preferences.
Without it, Neovim and tmux still work, but some icons may appear as boxes.

### Clipboard over SSH: local display and remote connection

Skip SSH configuration when running Neovim directly on an Ubuntu desktop.
The clipboard helper uses **X11**, so the local computer needs a working X
server. Windows Terminal alone does not provide one.

For **Windows + WSL**, use WSL 2 with WSLg. Check with `wsl -l -v` in PowerShell.
If VERSION is 1, convert it (replace the distribution name with yours):

```powershell
wsl --set-version Ubuntu-24.04 2
```

If an existing WSL installation needs GUI support, close/save running WSL work,
then run in administrator PowerShell:

```powershell
wsl --update
wsl --shutdown
```

Reopen Ubuntu. WSLg supplies DISPLAY automatically; do not replace it with a
hard-coded IP. See [Microsoft's WSL GUI setup](https://learn.microsoft.com/windows/wsl/tutorials/gui-apps)
for OS requirements and WSL 1-to-2 migration.

On the **local Ubuntu desktop or local WSL Ubuntu**, run:

```bash
sudo apt-get update
sudo apt-get install -y openssh-client xauth xclip
printf 'Local DISPLAY=%s\n' "$DISPLAY"
ssh -Y your-user@your-host
```

Replace the user/host with your SSH destination. Local DISPLAY must be set
before connecting. In the **new remote SSH shell**, after running setup there:

```bash
printf 'Remote DISPLAY=%s\n' "$DISPLAY"
printf 'lazyvim clipboard test' | ~/.local/bin/lazyvim-copy-clipboard
```

Paste into a local editor to confirm that clipboard sharing works. Reconnect
with `ssh -Y` and reattach tmux after reconnecting so its environment is refreshed.

If remote DISPLAY is empty despite a working local X server, ask the remote
administrator to enable X11 forwarding. On an Ubuntu SSH server, an administrator
can check the effective configuration and edit the appropriate SSH config:

```bash
sudo /usr/sbin/sshd -T | grep '^x11forwarding'
sudoedit /etc/ssh/sshd_config
```

Set `X11Forwarding yes`, accounting for any overrides in `sshd_config.d` or
Match blocks. Validate before reloading and keep the existing SSH session open:

```bash
sudo /usr/sbin/sshd -t && sudo systemctl reload ssh.service
```

Reconnect with `ssh -Y` and repeat the clipboard test. Setup already installs
remote xauth/xclip, but does not change SSH server policy.
See [Ubuntu OpenSSH configuration](https://documentation.ubuntu.com/server/how-to/security/openssh-server/).

### Copilot: sign in inside Neovim

Use a GitHub account with Copilot access. In Neovim, run:

```vim
:Copilot auth
```

Follow the displayed URL/device-code instructions in your local browser. Then
check with `:Copilot auth info`; use `:CopilotChat` to open chat. Credentials
are created on this machine and are not copied from the setup repository.
See [Copilot authentication](https://github.com/zbirenbaum/copilot.lua#authentication).

### GitHub PR reviews: Octo.nvim

Setup enables LazyVim's Octo extra and installs GitHub CLI (`gh`) 2.108.0 from
official Linux x86_64/ARM64 releases with SHA-256 verification. Octo and its
dependencies are pinned in `config/nvim/lazy-lock.json`. With `--skip-tools`,
provide a recent `gh` yourself. Authenticate on the machine running Neovim:

```bash
gh auth login
gh auth status
```

Then open Neovim in a GitHub repository and use **Space `g p`** to list PRs
or **Space `g i`** for Issues. The picker loads 100 open items at a time and
shows progress such as `Loaded 100/3102 · More available`. The keys are shown below
the input: **Ctrl+l** appends the next page; **Ctrl+g** searches GitHub across
the repository, including items not loaded locally and closed/merged items.
The search prompt accepts GitHub qualifiers such as `author:LOGIN`,
`label:bug` or `is:open`. An empty search returns to the original list;
cancelling leaves the current list unchanged. Space `g P` keeps Octo's search.

Typing in the picker filters only loaded items. If none match, the title says
`No matches in 100/3102` and points to Ctrl+l / Ctrl+g. Loading, exhausted
pages and retryable API failures have distinct states. Loading more preserves
the filter and existing results. GitHub search has a 1,000-result limit; the
picker asks you to narrow the search when the server's matching total exceeds
the available pages. Normal PR/Issue lists can continue through all pages.

Open a specific PR by number or URL:

```vim
:Octo pr edit 123
:Octo https://github.com/owner/repo/pull/123
:Octo review
```

Create an issue with `:Octo issue create` or `:Octo issue create OWNER/REPO`.
Choose a template, enter a title and answer whether to use the current buffer
as the body. Octo creates the issue during this flow, then opens its buffer;
edit the title/body there and use `:w` to update GitHub. Setup handles missing
or null issue-template lists in the pinned Octo version.
Repositories with no existing Issues are supported. The repository must have
Issues enabled, and the active `gh` account must have access. Check failures
with `gh repo view OWNER/REPO` and `gh auth status`; GitHub can return
`NOT_FOUND` for a private repository the active account cannot access. Octo
reports template API access errors before attempting to create an issue.

The review tab shows changed files and a two-sided diff. Use `]q` / `[q` to
move between files. In a diff buffer, `<localleader>ca` adds a line/range
comment and `<localleader>sa` adds a suggestion. LazyVim's local leader is
backslash (`\`), so press `\ c a` for a review comment. Save the comment with
`:w`, then use `:Octo review submit` when ready. The submit window supports
Ctrl+A to approve, Ctrl+R to request changes, and Ctrl+M to submit a comment.
`:checkhealth octo` checks the integration and GitHub authentication.

Octo loads on its command/keymaps or an `octo://` buffer, uses the existing
Snacks picker and mini.icons, and does not add Telescope or a separate file-icon
plugin. The first request reads the active account name locally with
`gh config get user --host HOST` to avoid a redundant synchronous authentication
request. Token-based/dynamic environments or missing local account settings use
Octo's original lookup. PR/Issue lists load fresh from GitHub with explicit pagination;
opening a picker or highlighting its summary does not load every page or PR body.
GitHub Projects v2 is disabled by default because PR review does not
require project-management scopes. GitHub login and PR access remain specific
to your account; setup does not store or copy authentication tokens.
See [Octo usage](https://github.com/pwntester/octo.nvim#-pr-reviews).

### Local diffs and PR source review: Diffview+

Setup installs [Diffview+](https://github.com/dlyongemallo/diffview-plus.nvim)
v0.40 at the revision in `config/nvim/lazy-lock.json`. It loads on its commands
or keymaps, uses the existing mini.icons provider and requires only Git.

| Key | Action |
| --- | --- |
| Space `g v` | Open working-tree/staged changes in Diffview |
| Space `g V` | Git history for the current source file |
| Space `g H` | Git history for the repository |
| Space `g q` | Close the current Diffview tab |

Space `g d` keeps the Snacks diff picker, and Space `g D` keeps the Gitsigns
diff for the current file. In Diffview, use Tab / Shift+Tab or `]q` / `[q` to
switch files, `]c` / `[c` to navigate diff hunks, and `g?` for help.

For a GitHub PR, open it with Space `g p` and use `:Octo pr checkout` to check
out its source locally. Fetch the actual target branch from its GitHub remote.
For example, when the PR targets `main` on `origin`:

```bash
git fetch origin main
```

```vim
:DiffviewOpen origin/main...HEAD
```

The triple dot compares the PR's commits against the merge base. Add
`--imply-local` to show the working-tree files on the right, with normal LSP
navigation and editing; this also includes your uncommitted edits to those
files. Use the PR's actual target branch and remote (for example `upstream`
when `origin` is GitLab). Return to Octo review for GitHub line comments and
`:Octo review submit`; Diffview's local file edits are saved to disk.

### Git identity: before creating commits

If the account has no Git identity yet, replace these examples with your own:

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

The fixed `HuyLe` prompt label does not set your Git identity or change your
Linux account. It appears only inside tmux; outside tmux the prompt shows the
actual username and hostname. Customize the prompt in `config/starship.toml`.

### Git prompt modes

The default `fast` prompt shows the Git branch, commit and merge/rebase state.
It skips Git status and added/deleted line counts to avoid scanning a large
working tree every time Bash shows a prompt. Use `full` when you want those
details back:

```bash
prompt-git full   # Show file status and added/deleted line counts
prompt-git fast   # Return to the default lightweight prompt
prompt-git        # Print the current mode
```

Switching takes effect at the next prompt without reloading Bash. The mode
survives `source ~/.bashrc` and is inherited by child shells. To make `full`
the default for new independent shells, put
`export LAZYVIM_PROMPT_GIT="${LAZYVIM_PROMPT_GIT:-full}"` before the managed
setup block in your `.bashrc`. Each existing tmux pane
keeps its own selection; use `prompt-git full` in a pane to change it.

In fast mode, run `git status --short` or `git diff --stat` when needed.
Setup installs `starship.toml` (fast) and generates `starship-full.toml` from
the same theme, so identity, colors and other prompt settings stay consistent.

## Updates and diagnostics

From the cloned repository:

```bash
git pull --ff-only
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
```

Restart Neovim. Reload an existing inner tmux server with **backtick, then `r`**.
Rerunning setup updates configuration files; a running tmux server keeps its
old key bindings until reloaded, even if Neovim is restarted. You can reload
the inner server directly without stopping sessions or their programs:

```bash
tmux -L lazyvim source-file "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/lazyvim.conf"
```

To verify the double-backtick binding, run
``tmux -L lazyvim list-keys -T prefix '`'``. It should show `last-window`.

Doctor checks commands, pinned tool versions, Mason executable links and parser
loading without installing anything. It does not validate local fonts, Copilot
login or end-to-end clipboard forwarding. It uses the dependency report from
the last successful full setup; after `--skip-plugins`, run full setup before
relying on this report. To inspect a failed installation:

```bash
tail -n 60 "${XDG_STATE_HOME:-$HOME/.local/state}/lazyvim-tmux-setup/last-plugin-restore.log"
```

## Shortcuts

Keys separated by "then" are pressed sequentially. The LazyVim leader is Space.

In editor buffers, drag with the left mouse button and release to copy the
selection automatically. This applies to code, Markdown, text and other files,
including selections across lines. The **Space c g** pane also supports
copying tree text and symbol details this way. Right-aligned location hints
are virtual text and are excluded. Copying leaves the editor in Normal mode
without changing the file. A plain click only moves the cursor. It uses the
same clipboard helper as terminal selections; copying to the local computer
over SSH requires the X11 forwarding described above.

### LazyVim terminal

| Keys | Action |
|---|---|
| Ctrl+/ | Show or hide the terminal |
| Space, then `t`, then `t` | Toggle this editor's terminal in Normal mode |
| F6 in the terminal | Toggle fullscreen; press again to restore its previous size |
| Space, then `f`, then `t` | Open a terminal at the project root |
| Space, then `f`, then `T` | Open a terminal in the current directory |
| Ctrl+\, then Ctrl+N | Enter the outer Neovim's terminal Normal mode |
| Enter in terminal Normal mode | Resume terminal input |
| Select text and release the mouse | Copy the selection |

With **Space c g** open in the current tab, **Ctrl+/** splits the call graph
column in half and opens the terminal below the graph. The editor keeps its
size. Use **Ctrl+k** to move up to the graph and **Ctrl+j** to return.
Press **Ctrl+/** in the terminal to hide it and give the graph its full
height again. **F6** restores the split after fullscreen. Without a graph
or enough room to split, the terminal opens as a float. **Space f t** and
**Space f T** keep their usual layout.

When running Neovim inside another Neovim terminal, **Ctrl+/** still
controls the outer terminal. Use **Space t t** in the inner editor or
call graph to open its own terminal. It floats or splits below the graph
just like **Ctrl+/**. To hide it, click back into the inner editor or
graph and press **Space t t** again. Shell input stays unchanged.

A new terminal starts in Bash. Hiding it preserves its shell and any attached
session. Reopening with Ctrl+/ selects window 1 in that terminal's attached
session, if window 1 exists. A plain Bash terminal remains unattached.
New shells outside tmux show a session table once, with Session,
Windows and Status columns. Each terminal lists only its own server:
normal terminals use the outer server, and LazyVim uses its dedicated server.
An empty server prints `Tmux sessions: none` without looking at another server.
Shells already inside tmux print nothing. An existing terminal does not rerun
startup when shown. Ctrl+/ hide/show does not repeat the list. Vim and Git editors inside the
terminal handle Esc, `:w`, and `:wq` themselves. Fullscreen keeps the same
shell and tmux session.

### Jump to generated Zephyr Devicetree

In a C/C++ buffer, put the cursor on a supported Devicetree expression such as
`DT_NODELABEL(uart0)` or `DT_PROP(DT_NODELABEL(uart0), current_speed)` and press
**Space `d t`**. The editor opens the generated `zephyr.dts` at the matching
node or property when `zephyr.dts` and `devicetree_generated.h` are available.
A CMake configuration with `west build --cmake-only` is sufficient; compiling
the firmware is not required.

To skip automatic build discovery, set the build directory in Neovim:

```vim
:lua vim.g.zephyr_build_dir = "build"
```

Relative paths start at the detected project root; absolute paths also work.
Point to the build directory containing `zephyr/`, and update the setting when
switching builds. Without this setting or a suitable `compile_commands.json`
symlink, the helper searches the project and offers a choice if several builds
are available. Build discovery runs in the background and includes ignored and
hidden build directories, regardless of their names. The selected build is
remembered for each project during the current Neovim session.

Header/DTS indexes and parsed C expressions are cached with bounded memory use.
Rebuilds and unsaved buffer changes invalidate the corresponding cached data.
To discover a newly added build, select a different one, or clear the caches:

```vim
:ZephyrDtsRefresh
```

Then press **Space `d t`** again. A configured `zephyr_build_dir` or suitable
compile database symlink still takes precedence; change/unset it to select a
different build through automatic discovery. Empty discovery results expire
after two seconds so a first build can be found without restarting Neovim.

If generated files are unavailable, the helper searches `.dts`, `.dtsi` and
`.overlay` sources asynchronously. The list shows paths, line numbers and code
excerpts for declarations/overrides, aliases, chosen properties or compatible
nodes. These are **candidates**: the active board, overlay order and instance
numbers are not resolved. Even a single candidate requires selection. Generated
`zephyr.dts` files are excluded from this source fallback.

Source search covers the project plus `dts/` and `boards/` under `ZEPHYR_BASE`
when outside the project. A conventional `<west-workspace>/zephyr` checkout is
also detected through `.west`; set `ZEPHYR_BASE` for a different checkout path.
No workspace indexing runs at startup. Searches are cancelled on a new request,
and their results cannot move a cursor/window/buffer whose context has changed.

### Jump between directories with zoxide + fzf

Setup enables `z` and `zi` in interactive Bash shells, including tmux panes
and the LazyVim terminal. Zoxide learns directories as you visit them and ranks
matches by frequency and recency. `zi` uses the installed fzf for selection.

| Command | Action |
|---|---|
| `z zephyr` | Jump to the highest ranked remembered directory matching `zephyr` |
| `z zephyr drivers` | Match a remembered path using both keywords |
| `zi zephyr` | Use fzf to choose from remembered directories matching `zephyr` |
| `zi` | Use fzf to choose from all remembered directories |

Press Enter to change directory; Esc or Ctrl+C cancels and keeps the current
directory. The database starts empty: visit projects with `cd` first, or seed
one explicitly with `zoxide add /path/to/project`. `cd` keeps its usual Bash
behavior. After jumping, use `ff` or `fs` to search the selected project.

Setup installs zoxide 0.11.0 from its official Linux release with SHA-256
verification. `--skip-tools` uses your existing zoxide and fzf; the pinned
zoxide requires fzf 0.51.0 or newer for interactive selection. Initialization
runs after Starship and is safe to repeat with `source ~/.bashrc`.
Zoxide stores its history under `${XDG_DATA_HOME:-$HOME/.local/share}/zoxide`;
setup backup/restore leaves that navigation history in place.
See the [zoxide documentation](https://github.com/ajeetdsouza/zoxide#readme).

### Find files and text in Bash

These commands work in a regular terminal, tmux and the LazyVim terminal:

| Command | Action |
|---|---|
| `ff` / `ff uart` | Find files, optionally starting with a fuzzy filename query |
| `fs` / `fs uart_init` | Search literal text; results update as you type |
| `ff uart drivers/` | Find files only below `drivers/` |
| `fs uart_init drivers/` | Search text only below `drivers/` |
| `fs -w uart_init drivers/` | Find the whole name `uart_init`, excluding `my_uart_init` and `uart_init_internal` |
| `fs -i UART_Init drivers/` | Search regardless of uppercase/lowercase in the query or files |
| `fs -iw UART_Init drivers/` | Combine case-insensitive and whole-word matching |
| `ff -d drivers/` / `fs -w -d drivers/` | Start an interactive search in a specific directory |

Use arrow keys to select, see a colored preview on the right, and press Enter
to open LazyVim (`nvim`) at the selected line. Esc or Ctrl+C cancels. Searches start in the
current directory, respect ignore files, and skip hidden files by default.
Text search uses smart case: lowercase queries ignore case; uppercase makes
the search case-sensitive, including with `-w`. Use `-i` to always ignore case.
Empty text queries do not scan the directory. Quote queries and
directory paths containing spaces: `fs 'device ready' 'board sources/'`.
Whole-word matching treats letters, digits and underscores as word characters.

The helpers recognize Ubuntu's `batcat` and `fdfind` executable names.
Setup installs fzf 0.76.0 from its official release with SHA-256 verification,
ahead of any system fzf on PATH. `--skip-tools` keeps your existing fzf instead.
To use a different Vim-compatible editor, add this to your own `.bashrc`:

```bash
export LAZYVIM_FIND_EDITOR='vim'
```

The default is `nvim`, using your installed LazyVim configuration in a separate
editor process inside the terminal. These commands do not change LazyVim's
Space `f f` and Space `s g` shortcuts.

### tmux inside LazyVim

Create a session with `tmux new -s work`, or attach with `tmux attach -t work`.
Inside tmux, create another session using **backtick, then `:`**, followed by
`new-session -s NAME` and Enter.

| Keys | Action |
|---|---|
| Backtick twice | Toggle the two most recently used windows in the current session |
| Backtick, then Tab | Toggle the two most recently used sessions |
| Backtick, then `c` | Create a window in the current session |
| Backtick, then `1`/`2`/`3` | Select a window by number |
| Backtick, then an arrow key | Move between panes |
| Backtick, then `%` | Split left/right |
| Backtick, then `"` | Split top/bottom |
| Backtick, then `s` | Choose a session |
| Backtick, then `d` | Detach and return to Bash |
| Backtick, then Esc | Type a literal backtick |
| Backtick, then `r` | Reload tmux configuration |
| `q` in copy mode | Stop browsing history and resume input |

Double backtick follows the last selected window: after using window 3, it
toggles between window 3 and the preceding window, rather than a fixed 1/2 pair.
Ctrl+/ reopening still selects window 1. If another window was active before
hiding the terminal, double backtick returns to it afterward. No window or
session is restarted.

Ctrl+A remains a secondary prefix; with nested tmux, it may need to be sent twice.
Outer tmux retains Ctrl+B/Ctrl+A.

Sessions use the separate `lazyvim` server and survive closing Neovim. From an
outside terminal, use `tmux -L lazyvim ls` or `tmux -L lazyvim attach -t work`.
