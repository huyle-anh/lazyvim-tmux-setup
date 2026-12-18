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
ripgrep, fd-find, bat, xclip and xauth), pinned Neovim/Node/Tree-sitter/Starship/fzf/zoxide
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

### LazyVim terminal

| Keys | Action |
|---|---|
| Ctrl+/ | Show or hide the terminal |
| F6 in the terminal | Toggle fullscreen; press again to restore its previous size |
| Space, then `f`, then `t` | Open a terminal at the project root |
| Space, then `f`, then `T` | Open a terminal in the current directory |
| Ctrl+\, then Ctrl+N | Enter the outer Neovim's terminal Normal mode |
| Enter in terminal Normal mode | Resume terminal input |
| Select text and release the mouse | Copy the selection |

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
