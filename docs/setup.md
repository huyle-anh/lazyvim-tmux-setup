[← README](../README.md)

# Machine setup and maintenance

[Install on Ubuntu](../README.md#installation) · [Fonts](#terminal-fonts) ·
[SSH clipboard](#clipboard-over-ssh) · [Git identity](#git-identity) ·
[Copilot](#copilot) · [Diagnostics](#diagnostics) · [Restore](#restore-a-backup)

## Before installation

### Windows and WSL

Install Ubuntu from **administrator PowerShell**. Restart if prompted,
then create your Linux username and password.

```powershell
wsl --install -d Ubuntu-24.04
```

Then run the Linux commands in the Ubuntu terminal. If Neovim will run on a
remote machine, SSH there and install this repository there instead.

### Ubuntu without sudo

If sudo is missing, an administrator must run the following **as root**,
replacing `your-user` with your Linux account. Log out and back in afterward.

```bash
apt-get update
apt-get install -y sudo git ca-certificates
usermod -aG sudo your-user
```

### What setup installs

Setup installs system packages (including CMake, Ninja, Vim, compilers, Git,
ripgrep, fd-find, bat, xclip and xauth), pinned Neovim/Node/Tree-sitter/Starship/fzf/zoxide/gh
binaries, pinned ble.sh for [Bash completion](shell.md), plugins, configured Mason tools/language servers and parsers.
It waits for dependency installation and verifies plugin commits against the
lockfile. If setup fails, it restores the files it replaced.

Setup also installs [global Claude Code instructions](../config/claude/CLAUDE.md)
to `~/.claude/CLAUDE.md` (or `$CLAUDE_CONFIG_DIR/CLAUDE.md`). An existing file is
backed up and comes back with `--restore`.

Installing pinned binaries requires Python 3.12+, supplied by Ubuntu 24.04.
Setup installs Python if absent. Configuration-only updates with `--skip-tools`,
doctor and restore can also run with Python 3.10.

Docker is only used by CI. Install project SDKs, cross-compilers and RTOS
workspaces separately. See the [tool versions](../tools.lock.json) and
[plugin revisions](../config/nvim/lazy-lock.json).

| Option | Effect |
|---|---|
| `--no-system-deps` | Skip apt packages |
| `--skip-tools` | Use the tools already on your PATH |
| `--skip-plugins` | Install configuration without restoring plugins |

## Terminal fonts

Install the font on the computer displaying the terminal, even over SSH.

### Windows Terminal

Install the font from Windows PowerShell outside WSL.

```powershell
winget install --exact --id DEVCOM.JetBrainsMonoNerdFont
```

If winget is unavailable, download [JetBrainsMono.zip](https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip),
extract it and right-click the `.ttf` files to **Install**. Close and reopen
Windows Terminal, then choose **Settings → Profiles → your Ubuntu profile →
Appearance → Font face → JetBrainsMono Nerd Font** (Mono variant if available)
and save.
See the [font installer](https://github.com/DevelopersCommunity/wix-JetBrainsMonoNF)
and [Windows Terminal font settings](https://learn.microsoft.com/windows/terminal/customize-settings/profile-appearance#font-face).

### Ubuntu desktop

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

## Clipboard over SSH

Skip SSH configuration when running Neovim directly on an Ubuntu desktop.
The clipboard helper uses **X11**, so the local computer needs a working X
server. Windows Terminal alone does not provide one.

### Windows and WSLg

For **Windows + WSL**, use WSL 2 with WSLg. Check with `wsl -l -v` in PowerShell.
If VERSION is 1, convert the distribution using its actual name.

```powershell
wsl --set-version Ubuntu-24.04 2
```

If an existing WSL installation needs GUI support, close/save running WSL work,
then update WSL in administrator PowerShell.

```powershell
wsl --update
wsl --shutdown
```

Reopen Ubuntu. WSLg supplies DISPLAY automatically. Do not replace it with a
hard-coded IP. See [Microsoft's WSL GUI setup](https://learn.microsoft.com/windows/wsl/tutorials/gui-apps)
for OS requirements and WSL 1-to-2 migration.

### Connect from the local machine

Use trusted X11 forwarding (`ssh -Y`) only with a host you trust.
Install the client tools and connect from your **local Ubuntu or WSL shell**.

```bash
sudo apt-get update
sudo apt-get install -y openssh-client xauth xclip
printf 'Local DISPLAY=%s\n' "$DISPLAY"
ssh -Y your-user@your-host
```

Replace the user/host with your SSH destination. Local DISPLAY must be set
before connecting. After setup, check the clipboard in the **remote SSH shell**.

```bash
printf 'Remote DISPLAY=%s\n' "$DISPLAY"
printf 'lazyvim clipboard test' | ~/.local/bin/lazyvim-copy-clipboard
```

Paste into a local editor to confirm that clipboard sharing works. Reconnect
with `ssh -Y` and reattach tmux after reconnecting so its environment is refreshed.

### Troubleshoot an empty remote DISPLAY

If remote DISPLAY is empty despite a working local X server, ask the remote
administrator to enable X11 forwarding. On an Ubuntu SSH server, an administrator
can check the effective configuration and edit the appropriate SSH config.

```bash
sudo /usr/sbin/sshd -T | grep '^x11forwarding'
sudoedit /etc/ssh/sshd_config
```

Set `X11Forwarding yes`, accounting for any overrides in `sshd_config.d` or
Match blocks. Validate before reloading and keep the existing SSH session open.

```bash
sudo /usr/sbin/sshd -t && sudo systemctl reload ssh.service
```

Reconnect with `ssh -Y` and repeat the clipboard test. Setup already installs
remote xauth/xclip, but does not change SSH server policy.
See [Ubuntu OpenSSH configuration](https://documentation.ubuntu.com/server/how-to/security/openssh-server/).

## Git identity

If the account has no Git identity yet, set your name and email.

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

The fixed `HuyLe` prompt label does not set your Git identity or change your
Linux account. It appears only inside tmux. Outside tmux the prompt shows the
actual username and hostname. Customize the prompt in [config/starship.toml](../config/starship.toml).

## Copilot

Start authentication in Neovim with a GitHub account that has Copilot access.

```vim
:Copilot auth
```

Follow the displayed URL/device-code instructions in your local browser. Then
check with `:Copilot auth info`. Use `:CopilotChat` to open chat. Credentials
are created on this machine and are not copied from the setup repository.
See [Copilot authentication](https://github.com/zbirenbaum/copilot.lua#authentication).

For pull requests and issues, [authenticate GitHub CLI](github.md#sign-in)
on the same machine.

## Reload tmux after an update

Reload an existing inner tmux server with **backtick, then `r`**.
Rerunning setup updates configuration files. A running tmux server keeps its
old key bindings until reloaded, even if Neovim is restarted. You can reload
the inner server directly without stopping sessions or their programs.

```bash
tmux -L lazyvim source-file "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/lazyvim.conf"
```

To verify the double-backtick binding, run
``tmux -L lazyvim list-keys -T prefix '`'``. It should show `last-window`.

## Diagnostics

Run `./setup.sh --doctor` from the repository.

Doctor checks commands, pinned tool versions, Mason executable links and parser
loading without installing anything. It does not validate local fonts, Copilot
login or end-to-end clipboard forwarding. It uses the dependency report from
the last successful full setup. After `--skip-plugins`, run full setup before
relying on this report. For a failed plugin installation, inspect the last restore log.

```bash
tail -n 60 "${XDG_STATE_HOME:-$HOME/.local/state}/lazyvim-tmux-setup/last-plugin-restore.log"
```

## Restore a backup

Use the manifest path printed by setup. Run this as the same user who
installed the configuration, replacing the example path.

```bash
./setup.sh --restore /path/to/manifest.json
```

Setup stores manifests under
`${XDG_STATE_HOME:-$HOME/.local/state}/lazyvim-tmux-setup/backups/`.
Restore moves the current files into a `before-restore-*` directory
beside the manifest and puts the original files back. A backup can be
restored once. Reload Bash and restart Neovim afterward.
