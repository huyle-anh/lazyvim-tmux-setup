# LazyVim + tmux + Starship

## Installation

For Ubuntu 24.04+ and Ubuntu on WSL. Requires Git, internet access, and sudo.
Run setup as your normal user; it requests sudo only for system packages.
Installs pinned Neovim, Node, Tree-sitter and Starship binaries, plus CMake,
Ninja, Vim and build tools. Installing pinned tools requires Python 3.12+
(provided by Ubuntu 24.04). Configuration-only updates with `--skip-tools`,
doctor and restore can also run with Python 3.10.
Setup waits for configured Mason tools, language servers and Tree-sitter
parsers to finish installing and verifies the pinned plugin commits. Existing
configuration is backed up automatically.

```bash
git clone https://github.com/huyle-anh/lazyvim-tmux-setup.git
cd lazyvim-tmux-setup
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
nvim
```

**Reload the shell configuration before starting a new Neovim instance.**
Existing Neovim processes do not load the updated keymaps automatically.

- Bash uses the `nerd-font-symbols` Starship preset. Inside tmux, the label is
  fixed to ` HuyLe |`; outside tmux it shows the actual username and hostname.
  After the label, the prompt shows the directory, Git branch, 7-character commit
  hash, status, added/deleted line counts and command duration. The prompt arrow
  stays on its own line. Tool and language modules (`via ...`) are omitted.
  Select a Nerd Font in your local terminal to display the prompt icons.
  Edit `config/starship.toml` in this repository and rerun setup to customize it.
- For clipboard copying over SSH, use `ssh -Y` with working X11 forwarding.
  If a saved DISPLAY stops working, copying retries displays recorded by tmux.
  A working X11 connection and local clipboard sharing are still required.
- For Copilot, run `:Copilot auth`. Select a Nerd Font in your local terminal for icons.

### Update

From the cloned repository:

```bash
git pull --ff-only
./setup.sh
source ~/.bashrc
hash -r
```

Restart Neovim. Reload an existing inner tmux server with **backtick, then `r`**.

`./setup.sh --doctor` checks commands, pinned tool versions, Mason executable
links and parser loading without installing anything. It uses the dependency
report from the last successful full setup; after a configuration-only install
with `--skip-plugins`, run full setup before relying on this report.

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
session. New shells outside tmux show a session table once, with Session,
Windows and Status columns. Each terminal lists only its own server:
normal terminals use the outer server, and LazyVim uses its dedicated server.
An empty server prints `Tmux sessions: none` without looking at another server.
Shells already inside tmux print nothing. An existing terminal does not rerun
startup when shown. Ctrl+/ hide/show does not repeat the list. Vim and Git editors inside the
terminal handle Esc, `:w`, and `:wq` themselves. Fullscreen keeps the same
shell and tmux session.

### tmux inside LazyVim

Create a session with `tmux new -s work`, or attach with `tmux attach -t work`.
Inside tmux, create another session using **backtick, then `:`**, followed by
`new-session -s NAME` and Enter.

| Keys | Action |
|---|---|
| Backtick twice | Toggle the two most recently used sessions |
| Backtick, then Tab | Same session-switching action |
| Backtick, then an arrow key | Move between panes |
| Backtick, then `%` | Split left/right |
| Backtick, then `"` | Split top/bottom |
| Backtick, then `s` | Choose a session |
| Backtick, then `d` | Detach and return to Bash |
| Backtick, then Esc | Type a literal backtick |
| Backtick, then `r` | Reload tmux configuration |
| `q` in copy mode | Stop browsing history and resume input |

Ctrl+A remains a secondary prefix; with nested tmux, it may need to be sent twice.
Outer tmux retains Ctrl+B/Ctrl+A.

Sessions use the separate `lazyvim` server and survive closing Neovim. From an
outside terminal, use `tmux -L lazyvim ls` or `tmux -L lazyvim attach -t work`.
