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
to `~/.claude/CLAUDE.md`. An existing file is backed up and comes back with
`--restore`.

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
| `--slack` | Also install or update the personal Slack bridge |
| `--slack-remove` | Permanently delete the stopped local bridge's programs, tokens, configuration, backups and CLI sessions |

## Slack

Run `./setup.sh --slack` for the usual editor setup plus `lazyvim-slack` and
`slack-connect` in `~/.local/bin`.
Setup creates a single private configuration file at
`${XDG_CONFIG_HOME:-~/.config}/lazyvim-slack/config.toml` with mode `0600`.
Reinstalling or restoring the programs preserves an existing file.
Default setup leaves Slack untouched. The Slack flag downloads the
checksum-verified Slack SDK even with `--skip-tools`. Use Python 3.11+
or install `python3-tomli` for Python 3.10. Setup backs up the executable and
never starts the bot or stores tokens.

**Slack DMs can run the CLI as your Linux user.** Only authorize trusted members.
The bridge startup directory sets the CLI starting directory. A command you approve can access
files outside the repository, credentials and connected devices.

### Connect one or both apps

1. Install `codex` or `claude` on PATH and sign in locally. Tested with
   Codex CLI 0.180.0 and Claude Code 2.1.358.
2. [Create a Slack app](https://api.slack.com/apps) for each agent from the
   [app manifest](../templates/slack-app.yaml). For Claude, replace both
   `Codex Local` names with `Claude Local`.
   Both use Socket Mode, DM events and interactive approval buttons.
   For existing apps, enable **Interactivity & Shortcuts** and the Messages
   tab, subscribe to `message.im` and grant `chat:write` and `im:history`.
   For channels, also subscribe to the bot event `app_mention` and add
   `app_mentions:read`, `channels:read` and `groups:read`. Reinstall each app
   to the workspace after adding scopes and invite both bots into the channel.
3. In **Basic Information**, generate an app token with `connections:write`.
   Install the app in your Slack workspace and copy the bot token from
   **OAuth & Permissions**. Use a different token pair for each bot.

### First DM

After `source ~/.bashrc`, run `slack-connect` from any directory to start both
agents. The alias `slack-connect both` also works. If you have only one app,
run `slack-connect codex` or `slack-connect claude` to use only its tokens.
With an untouched configuration template, the launcher asks for your workspace
ID and member ID. You can also fill in the file manually.
Each bot prints `Connected to Slack` after Slack confirms its Socket Mode
connection. Wait for `Listening for Slack messages`, then send `!status`
to the app in Slack. The bridge runs in the foreground. Press Ctrl+C
to stop all bots started by this command.

### Configure Slack

Edit `~/.config/lazyvim-slack/config.toml` before launch to skip token prompts.
Put each app's tokens under its own section. A blank token for a selected
agent prompts for hidden input. After Slack confirms each connection,
`slack-connect` saves that bot's prompted tokens in this file with mode
`600`. To replace a token, clear its value and reconnect. Tokens in
this file are plaintext. Do not commit or share it.

Use `workspace_id` for the Workspace ID and `member_ids` for the list of Slack
Member IDs.

Run `slack-connect` from the directory where you want the CLI to start.
No project sections or channel mapping are required. Describe the target
directory in your message, for example “Work in /workspace/hmi, inspect the
build error and fix it.” The agent can use that path in commands and tools.
Continue in the same conversation to retain its context. A shell `cd`
applies to that shell command. The bridge itself keeps its startup directory.
Old `[projects.*]` sections are ignored and can be removed.

```toml
[slack]
workspace_id = "T0123456789"
member_ids = ["U0123456789"]

[codex]
app_token = ""  # xapp-...
bot_token = ""  # xoxb-...

[claude]
app_token = ""  # xapp-...
bot_token = ""  # xoxb-...

```

For example, start the bridge with:

```bash
cd /workspace
slack-connect
```

Keep each app connected to one bridge only. Slack can send a request to
[any active Socket Mode connection](https://docs.slack.dev/apis/events-api/using-socket-mode/).
A local lock prevents duplicate processes under the same state directory.

### Control a CLI from a DM

Open **Codex Local** or **Claude Local** in Slack and describe the task in a
direct message. Only an authorized member in the configured workspace can
start a turn. Shared conversations and slash commands are ignored.
The CLI starts in the directory where you launched the bridge.

In a public or private channel, mention the bot on every message, for example
`@Codex Review this project`. The bot replies directly in the channel, or
in the thread when you mention it inside a thread. Each bot keeps one
session per member in the channel and one per thread. With both bots connected, mentions reach each CLI as
`@Codex` and `@Claude`, and each CLI is told which one it is, so one
message can give each bot a role. The bots still start at once and do not
read each other's replies. Logs and answers are visible to channel members. Only the
authorized member who started a request can approve it.

| Message | Effect |
|---|---|
| `!new` | Start a fresh conversation on the next message |
| `!status` | Check the current job |
| `!stop` | Interrupt the current turn and keep the conversation |

Each bot can have one active turn at a time. A message sent in the same
conversation while a turn runs goes to that turn, like typing in the
terminal. Codex adds it to the current turn. Claude answers it after the
current reply. `!stop` asks the CLI to interrupt and forces a stop after
10 seconds. The session ID is kept after an interrupt, timeout or error.
The bridge starts a separate CLI session per bot, member, DM, thread and
starting directory. Continue in the same conversation to resume it. The bridge keeps
up to 64 session IDs in memory. Restarting clears these IDs. Slack keeps its messages, and the
CLIs keep their transcripts after `!new`. `--slack-remove` deletes the
transcripts the bridge started.

The bridge updates one progress message with the last 12,000 characters
of activity. Look there for commands, command output, errors, tool names,
file paths and any patches reported by the CLI. The message refreshes
every few seconds with the elapsed time, so a silent step still shows
the agent is alive. After each approval or question, a new progress
message continues below it. The log uses a monospace code block and the
final answer uses Slack formatting. Approval requests stay plain text so the
command appears exactly as sent. Codex can stream output as it runs. Claude usually reports
output when a tool returns. The final answer arrives as a separate message.
Shell scripts may modify files without reporting a diff.

When a CLI asks a question, reply in the same conversation within five
minutes. Type an option number, a comma-separated list for multiple
selections or a free-text answer. Codex uses the experimental
`default_mode_request_user_input` feature for this bridge process only.
Do not enter passwords or API keys in Slack. Logs can contain source code
and sensitive data even with filtering for common credential formats.
This view shows CLI events. It cannot attach to a running terminal, operate
full-screen programs or forward arbitrary keystrokes.

The bridge forwards CLI permission prompts as
**Approve once** and **Reject** buttons. Review the full command or tool
input before approving. A decision is valid for one request from that bot,
member and DM for five minutes. Oversized requests are denied. Ask for smaller
steps. Turns time out after 30 minutes.

Codex uses its app server with manual review of untrusted actions. Claude
uses manual permissions with explicit prompts for Bash, Edit and Write.
Codex runs read-only commands such as `cat` without a prompt and can read any
file your Linux user can, such as `~/.ssh`. Its replies are stored in Slack.
Codex input to a running terminal and network requests are always denied.
The CLI decides which operations prompt. A single script may perform several
actions, including flashing or resetting hardware. Review scripts locally
and use a dedicated Linux account with only the permissions you need.
The bridge forwards PATH and a small set of login variables. Source any
required SDK environment in the command.

### Remove Slack

Run as the same Linux user with the same XDG directories used during setup.

```bash
./setup.sh --slack-remove
```

**This permanently deletes both agents’ local configuration and tokens without a prompt.**
Stop the bridge with Ctrl+C first; the command refuses to run while it is running.
It removes the following items.

- `~/.local/bin/slack-connect` and `~/.local/bin/lazyvim-slack`
- `${XDG_CONFIG_HOME:-~/.config}/lazyvim-slack/`, including `config.toml`
- `${XDG_STATE_HOME:-~/.local/state}/lazyvim-slack/`, including the lock
- Slack SDK wheels in the setup cache
- Bridge programs and Slack configuration in editor backups, and their
  entries in backup manifests, so `--restore` cannot bring the bridge back
- Codex sessions started by the bridge, deleted through `codex app-server`
- Claude sessions the bridge recorded in its state directory. Sessions from
  bridges installed before this list existed cannot be told apart and stay

You can repeat the command. It skips apt, editor setup and plugin installation.
Other editor backups, unrelated programs, shared packages, terminal CLI
sessions, CLI logins and Git projects are preserved. Workspace apps, messages and token
validity are controlled separately in Slack. Unset any manually exported tokens
in other shells yourself.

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
