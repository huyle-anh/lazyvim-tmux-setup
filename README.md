# LazyVim + tmux setup

Portable LazyVim and gpakosz/.tmux configuration. Clone this repository on
another Ubuntu/Debian machine and run one command to install dependencies,
pinned tools, configuration files, and plugins.

## Installation

Supports Linux x86_64 and ARM64, primarily Ubuntu 24.04+ and Ubuntu on WSL.
Git, network access, and sudo access are required. Setup bootstraps Python 3
when missing on Ubuntu/Debian. Ubuntu 24.04 is the validated target.
Run setup as the editor's user, not with sudo; it invokes sudo only for apt.

```bash
git clone <repo-url> lazyvim-tmux-setup
cd lazyvim-tmux-setup
./setup.sh
source ~/.bashrc
hash -r
nvim
```

You can also clone a copy hosted on another machine over SSH:

```bash
git clone YOUR_USER@OLD_MACHINE:/workspace/lazyvim-tmux-setup
cd lazyvim-tmux-setup
./setup.sh
source ~/.bashrc
hash -r
nvim
```

Replace `YOUR_USER` with your SSH username and `OLD_MACHINE` with the hostname
or IP address of the machine hosting the repository.

Setup installs system packages through apt, then installs tools and
configuration under your account. **Activate the shell configuration before
opening Neovim:** run `source ~/.bashrc` and `hash -r`, or open a new Bash shell.
An executed setup script cannot change the environment of its calling shell.
Close existing Neovim instances and start a new one so the new keymaps load.

Neovim uses a tarball installation and does not require FUSE or AppImage support.
Setup waits for Mason and Tree-sitter installation to finish before reporting
success. The final output lists the installed configuration and launcher paths.

After starting the new Neovim instance, press Ctrl+/ and verify inside its
terminal:

```bash
type -t tmux
printf 'NVIM=%s\n' "${NVIM-<unset>}"
```

Expected output:

```text
function
NVIM=<unset>
```

If the launcher file is missing, installation did not persist under that user
account; reloading `.bashrc` cannot create it. Check setup's exit status and
installation log instead of treating that case as a shell activation issue.

Pinned components:

- Neovim **0.12.6**, Node.js **24.22.1**, and Tree-sitter CLI **0.27.1**, with
  SHA-256 checksums for x86_64 and ARM64 assets.
- 44 plugins in `config/nvim/lazy-lock.json`; lazy.nvim bootstrap is pinned too.
- gpakosz/.tmux at `58a3dcc0d718ec0fa1c0d5a2fddd640a1ad7a5b7`, including local
  modifications captured in `vendor/oh-my-tmux/local-changes.patch`.
- CopilotChat, outline, dashboard, clangd/CMake configuration, and a Zephyr
  Devicetree navigation helper.

## Terminals and sessions

- Ctrl+/ opens or hides the terminal inside LazyVim.
- Each new LazyVim instance starts its terminal in Bash, without creating or
  attaching a tmux session automatically.
- Hiding and reopening a terminal within the same LazyVim instance preserves
  its shell and attached tmux session.
- The inner tmux uses a dedicated server named `lazyvim`; outer tmux uses the
  default server.
- Both servers share gpakosz configuration and appearance, with separate prefixes.

From Bash in the LazyVim terminal:

```bash
tmux new -s ci
tmux attach -t ci
```

When already inside the inner server, `attach -t ci` becomes
`switch-client -t ci` to avoid nesting another client. To create a session
while inside tmux:

```bash
tmux new-session -d -s test
tmux switch-client -t test
```

| Keys inside LazyVim tmux | Action |
|---|---|
| Backtick, then an arrow key | Move between panes |
| Backtick, then `%` / `"` | Split left/right or top/bottom |
| Backtick, then `s` | Select a session |
| Backtick, then Tab | Toggle recent sessions; a new client selects the most recently used other session |
| Backtick, then `d` | Detach and return to Bash |
| Backtick twice | Type a literal backtick |
| Backtick, then `r` | Reload shared configuration and inner-server overrides |

Ctrl+A remains a secondary prefix. If an outer tmux intercepts Ctrl+A, send
that prefix twice to reach the inner server. Backtick avoids this extra step.
Outer tmux retains Ctrl+B/Ctrl+A.

To access LazyVim sessions from outside:

```bash
tmux -L lazyvim ls
tmux -L lazyvim attach -t ci
```

## Editors inside the terminal

Ctrl+/, `<leader>ft`, and `<leader>fT` all use the isolated terminal launcher.
The terminal runs its own shell. It drops parent Neovim endpoints and inherited
editor overrides, then lets Bash startup files and Git configuration choose the
editor. Git commands therefore respect `core.editor` rather than a parent
Neovim address. SSH, DISPLAY, PATH and account configuration remain available.

Esc is passed through to terminal applications, including repeated presses.
This lets Vim handle `Esc`, `:w` and `:wq` itself. To enter the outer Neovim's
terminal Normal mode explicitly, press `Ctrl+\` followed by `Ctrl+N`. Ctrl+/ still
hides or shows the terminal.

After updating an existing installation, restart LazyVim and reload the inner
tmux configuration with `tmux -L lazyvim source-file ~/.config/tmux/lazyvim.conf`
(or its XDG configuration path). New terminal shells and tmux panes use the
isolated environment. Already-running shells retain their environment; clear
inherited editor overrides there with:

```bash
unset NVIM NVIM_LISTEN_ADDRESS VIM VIMRUNTIME EDITOR VISUAL GIT_EDITOR GIT_SEQUENCE_EDITOR
```

## Copy on selection

Selecting text in the terminal and releasing the mouse copies it using `xclip`.
For remote use, connect with `ssh -Y` and ensure X11 forwarding works. Clipboard
access requires a working X server; setup cannot configure your local desktop
or X server. The helper reports errors when DISPLAY is unavailable or unusable.

Neovim returns to terminal-input mode after copying. If scrolling puts tmux
into copy mode, press `q` to return to the shell. If the Neovim terminal is in
Normal mode, press Enter to resume terminal input.

Automatic Windows keyboard-language switching is not included.

## Backups, reruns, and restore

Setup backs up existing configuration before replacing differing files,
including Neovim configuration, tmux configuration, helpers, legacy tmux files
in HOME, and `.bashrc`. It does not reload or stop existing tmux servers or
sessions on the installation machine.

The backup manifest is printed at the end of setup and stored at:

```text
~/.local/state/lazyvim-tmux-setup/backups/<timestamp>/manifest.json
```

Rerunning setup with identical configuration does not create redundant backups.
If plugin setup fails, replaced configuration files are rolled back. To restore
an earlier configuration manually:

```bash
./setup.sh --restore ~/.local/state/lazyvim-tmux-setup/backups/TIMESTAMP/manifest.json
```

Restore saves the configuration it replaces under `before-restore-*`.
Each backup can be restored once. Restore does not uninstall apt packages or
remove download/plugin caches. Run it as the same user who created the backup.

## Options

```bash
./setup.sh --no-system-deps                 # System dependencies are already installed
./setup.sh --no-system-deps --skip-tools    # Use existing Neovim and Node installations
./setup.sh --no-system-deps --skip-tools --skip-plugins # Configuration only; can run offline
./setup.sh --doctor
python3 -m unittest discover -s tests -v
RUN_TMUX_TESTS=1 python3 -m unittest discover -s tests -v  # Include real terminal/tmux tests
RUN_TMUX_TESTS=1 RUN_NVIM_TESTS=1 python3 -m unittest discover -s tests -v # Include nested Git/Vim editing
```

Setup supports `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME`, and
`XDG_CACHE_HOME`. Tools and helpers are installed in `~/.local/bin`.
The repository can be moved or deleted after installation: configuration is
copied into your account and does not depend on symlinks to the checkout.

## Per-machine configuration

- Authenticate with `:Copilot auth` to use Copilot/CopilotChat features.
- Install and select a Nerd Font in your local terminal application for icons.
- Configure Codex accounts and credentials separately if needed.
- Run `:checkhealth` to inspect language servers and project-specific dependencies.

The repository does not include SSH keys, login tokens, Codex history, running
tmux sessions, editor caches, configuration backups, or Windows keyboard helpers.

## License and sources

The starter configuration and additions use Apache-2.0. The vendored gpakosz
files retain their original MIT/WTFPLv2 licenses and headers under
`vendor/oh-my-tmux`.

Checksum sources are recorded in `tools.lock.json`:

- https://github.com/neovim/neovim/releases/expanded_assets/v0.12.6
- https://nodejs.org/dist/v24.22.1/SHASUMS256.txt
- https://github.com/tree-sitter/tree-sitter/releases/expanded_assets/v0.27.1
