# LazyVim + tmux + Starship

Set up Neovim, tmux and Bash on Ubuntu for C/C++ and Zephyr development.
Use the same shortcuts locally, in WSL or over SSH.

[Install](#installation) · [Shortcuts](#shortcuts) · [Guides](#guides) · [Update](#updates-and-diagnostics)

## Installation

Run setup **on the machine where you use Neovim**. For SSH, connect to the
remote host first. For a new Windows machine, start with [Windows and WSL](docs/setup.md#windows-and-wsl).

You need Ubuntu 24.04 or newer, Bash, internet access and
[sudo access](docs/setup.md#ubuntu-without-sudo). CI covers x86_64.
ARM64 binaries are available, but installation on ARM64 has not been
tested end to end.

Run the following commands as your regular user. Only the package commands
need `sudo`. Setup backs up the configuration files it replaces.

```bash
sudo apt-get update
sudo apt-get install -y git ca-certificates
git clone https://github.com/huyle-anh/lazyvim-tmux-setup.git
cd lazyvim-tmux-setup
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
nvim
```

Setup installs [tools, plugins and language servers](docs/setup.md#what-setup-installs).
Keep the printed [backup manifest](docs/setup.md#restore-a-backup) for rollback.

### First run

| Where | Task |
|---|---|
| Computer displaying the terminal | [Install a Nerd Font](docs/setup.md#terminal-fonts) for icons |
| SSH connection | [Enable clipboard sharing](docs/setup.md#clipboard-over-ssh) for mouse selections |
| Machine running Neovim | [Set Git identity](docs/setup.md#git-identity) and [sign in to GitHub](docs/github.md#sign-in) |
| Inside Neovim | [Authenticate Copilot](docs/setup.md#copilot) if you use it |

## Shortcuts

In Normal mode, press spaced keys in sequence. For `Ctrl+/`, hold Ctrl
and press slash. Uppercase letters matter.

| Task | Keys |
|---|---|
| Find files / search text | `Space f f` / `Space s g` |
| Show a call graph, [inspect structs](docs/navigation.md#inspect-structs) or [inspect Zephyr devices](docs/navigation.md#inspect-a-device) | `Space c g` |
| Pick incoming call sites / outgoing definitions | `g a i` / `g a o` |
| Jump to a Zephyr Devicetree node or property | `Space d t` |
| [Select a Zephyr build](docs/navigation.md#choose-a-build) for clangd, Kconfig and Devicetree | `Space z b` |
| Show or hide the outer terminal | `Ctrl+/` |
| Toggle the current editor's terminal, including nested Neovim | `Space t t` |
| Toggle terminal fullscreen | `F6` |
| List GitHub pull requests / issues | `Space g p` / `Space g i` |
| Compare a GitHub PR or GitLab MR | `Space g m` |
| Open / close Diffview | `Space g v` / `Space g q` |
| Copy selected text | Drag with the left mouse button and release |

**Inside LazyVim's tmux**, press backtick twice to switch between the last
two windows, or backtick then Tab to switch sessions.

**In Bash**, use `z zephyr` to jump to a known directory, `zi` to choose one,
`ff uart` to find files and `fs uart_init` to search their contents.

## Guides

| Guide | Common tasks |
|---|---|
| [Terminal and tmux](docs/terminal.md) | Split below the call graph, use nested Neovim, manage sessions |
| [Code navigation](docs/navigation.md) | Follow calls, inspect `CONFIG_*` values, choose a Zephyr build |
| [GitHub and Diffview](docs/github.md) | Find PRs, submit reviews, create issues, compare branches |
| [Bash commands](docs/shell.md) | Jump with zoxide, search with fzf, tune the Git prompt |
| [Machine setup](docs/setup.md) | Configure WSL, fonts and clipboard, diagnose errors, restore backups |
| [Tests](tests/README.md) | Run setup and editor regression checks |

## Updates and diagnostics

From the cloned repository, run the following commands.

```bash
git pull --ff-only
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
```

Restart Neovim. In an existing LazyVim tmux session, press backtick then
`r` to [reload the bindings](docs/setup.md#reload-tmux-after-an-update).

For a read-only check, run `./setup.sh --doctor` on its own.
See [diagnostics](docs/setup.md#diagnostics) for logs and coverage.
