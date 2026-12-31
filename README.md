# LazyVim + tmux + Starship

An Ubuntu setup for C/C++ and Zephyr development in Neovim, tmux and Bash.
Use it locally, in WSL or over SSH.

[Install](#installation) · [Update](#update) · [Shortcuts](#shortcuts) ·
[Workflows](#workflows) · [Documentation](#documentation)

## Installation

Run setup **on the machine running Neovim**. For SSH, connect first.
Use Ubuntu 24.04 or newer with Bash, internet access and [sudo](docs/setup.md#ubuntu-without-sudo).
CI covers x86_64. ARM64 binaries are available but untested end to end.

Run these commands as your regular user:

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

Setup replaces your Neovim, tmux and Starship configuration and
`~/.claude/CLAUDE.md`, and adds a managed block to `~/.bashrc`. It backs
up each file it changes. Keep the printed
[backup manifest](docs/setup.md#restore-a-backup) to restore them.

For an optional [Slack bridge for Codex and Claude Code](docs/setup.md#slack),
run `./setup.sh --slack`. Fill in `~/.config/lazyvim-slack/config.toml` and run
`slack-connect` for both agents, or `slack-connect codex` or `slack-connect claude` for one.
[Authorized DMs run the native CLI](docs/setup.md#control-a-cli-from-a-dm) as your Linux user. Review permissions before connecting.
Default setup skips Slack entirely. [Remove the local bridge](docs/setup.md#remove-slack)
with `./setup.sh --slack-remove`. This permanently deletes local Slack tokens and configuration.

After installing: [Windows and WSL](docs/setup.md#windows-and-wsl) · [Fonts](docs/setup.md#terminal-fonts) ·
[SSH clipboard](docs/setup.md#clipboard-over-ssh) · [Git identity](docs/setup.md#git-identity) ·
[GitHub login](docs/github.md#sign-in) · [Optional Copilot login](docs/setup.md#copilot)

## Update

From the cloned setup repository:

```bash
git pull --ff-only
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
```

Restart Neovim. In existing tmux sessions, press backtick then `r` to
reload bindings. `./setup.sh --doctor` on its own is a read-only check.

## Shortcuts

In Neovim, press `Esc`, then `Space` and pause to see every group. Type
each key in sequence. Uppercase letters matter. `Space ?` lists shortcuts
for the current buffer.

| Looking for | Keys | Section |
|---|---|---|
| Files and text | `Space f f` · `Space s g` | [Find](#find) |
| Buffers and windows | `Space b b` · `Space w m` | [Buffers and windows](#buffers-and-windows) |
| Callers and callees | `Space c g` · `g a i` · `g a o` | [Code](#code) |
| Zephyr builds and Devicetree | `Space z b` · `Space z d` | [Zephyr](#zephyr) |
| Local diffs and history | `Space g v` · `Space g V` | [Git and Diffview](#git-and-diffview) |
| PR or MR comparison | `Space g m` | [Git and Diffview](#git-and-diffview) |
| GitHub PRs and reviews | `Space g p` · `Space r s` | [GitHub review](#github-review) |
| Terminal in Neovim | `Space t t` · `Ctrl+/` | [Terminal](#terminal) |
| tmux windows, sessions and copy | Backtick | [tmux](#tmux) |
| Bash directory jumps and search | `z` · `ff` · `fs` | [Bash](#bash) |

### Find

| Keys | Action |
|---|---|
| `Space f f` | Find files |
| `Space s g` | Search project text |
| `Space e` | Open the file explorer |

### Buffers and windows

| Keys | Action |
|---|---|
| `Space b b` | Switch to the previous buffer |
| `Space b d` | Close the current buffer |
| `Space w m` | Toggle window zoom |
| `Space w d` | Close the current window |
| `Ctrl+w p` | Return to the previous window |

### Code

Place the cursor on a function name. Call hierarchy keys need a language
server that supports it. Keys starting with `g` need no `Space`.

| Keys | Action |
|---|---|
| **`Space c g`** | Open the call graph and symbol inspector |
| `g a i` | Pick a call site in a caller |
| `g a o` | Pick a callee definition |

The inspector follows the cursor by default: move between functions,
variables, structs and macros to update the same pane.

| In the inspector | Action |
|---|---|
| `f` / `r` / `q` | Pin or resume following / refresh / close |
| `Tab` / `Shift+Tab` | Next / previous actionable row |
| `l` / `h` | Expand / collapse or move to parent |
| `Enter` | Open the previewed location or toggle a section heading |
| `gd` / `gs` | Open the definition / choose a call site |

### Zephyr

| Keys | Action |
|---|---|
| `Space z b` | Select a build for clangd, Kconfig and Devicetree |
| `Space z d` | Jump to a Devicetree node or property |
| `Space c g` | Inspect `CONFIG_*` values, devices or initialization details |

`Space d t` remains a Devicetree alias when `nvim-dap` is absent.

### Git and Diffview

| Keys | Action |
|---|---|
| `Space g s` / `Space g S` | Git status / browse stashes |
| **`Space g v`** | Open staged and unstaged changes or resolve conflicts |
| **`Space g m`** | Compare a GitHub PR or GitLab MR without checkout |
| `Space g d` / `Space g D` | Diff picker / current file diff |
| `Space g V` / `Space g H` | File history / repository history |
| `Space g q` | Close the current Diffview or Octo review tab |

In Diffview and Octo review:

| Keys | Action |
|---|---|
| `Space h` / `Space e` | Toggle / focus the file list |
| `]q` / `[q` | Next / previous file |
| `]c` / `[c` | Next / previous change |
| `R` | Fetch the latest revision in a `Space g m` comparison; redraw the file list in Octo |

### GitHub review

Run `gh auth login` once on the machine running Neovim.
[Original Octo keys](docs/github.md#review-a-pull-request) still work.

| Keys | Where | Action |
|---|---|---|
| `Space g p` / `Space g P` | Anywhere | List / search pull requests |
| `Space g i` / `Space g I` | Anywhere | List / search issues |
| `Space r s` | PR page | Start or resume review |
| `Space r c` | PR, diff or thread | Add a comment |
| `Space r a` | Diff or thread | Suggest a change |
| `Space r r` | PR or thread | Reply |
| `Space r t` / `Space r T` | PR or thread | Resolve / reopen a thread |
| `Space r v` | Diff or file list | Mark file viewed or unviewed |
| `Space r S` | Diff or file list | Open the submission form |
| `Ctrl+a` / `Ctrl+r` / `Ctrl+m` | Submission form, after `Esc` | Approve / request changes / comment only |

### Terminal

| Keys | Action |
|---|---|
| `Space t t` | Toggle this editor's terminal, including in nested Neovim |
| `Ctrl+/` | Show, focus or hide the outer terminal |
| `F6` | Toggle terminal fullscreen |
| `Ctrl+k` / `Ctrl+j` | Move up to the graph / down to the terminal |

### tmux

| Keys | Action |
|---|---|
| Backtick twice | Switch between the last two windows in this session |
| Backtick then `Tab` | Switch between the last two sessions |
| Backtick then `c` / `d` | Create a window / detach |
| Backtick then `%` / `"` | Split left/right or top/bottom |
| Backtick then an arrow | Move between panes |
| Left drag and release | Copy the selection in Neovim, a shell or Claude Code |

Copying over SSH needs [X11 forwarding](docs/setup.md#clipboard-over-ssh).

### Bash

| Command | Action |
|---|---|
| `z` then `Tab` / `Tab Tab` | List child directories / open zoxide history in fzf |
| `z dr` then `→` | Accept the inline suggestion, such as `drivers/` |
| `z zephyr` | Jump to the best matching remembered directory |
| `ff uart` / `fs uart_init` | Find files by name / search file contents |
| `prompt-git` | Show the current prompt mode |
| `prompt-git fast` | Show branch, commit and Git operation state (default) |
| `prompt-git full` | Also show file status and added/deleted line counts |

## Workflows

<details>
<summary><strong>Read code with a terminal below the graph</strong> — Space c g → Space t t</summary>

Place the cursor on a function and press `Space c g`. In the editor or
graph, press `Space t t` in Normal mode. Only the right column splits.

```text
+-------------------------+---------------------+
| SOURCE                  | CALL GRAPH          |
|                         | Incoming            |
| int uart_init(void)     | Outgoing            |
| {                       +---------------------+
|     ...                 | TERMINAL            |
| }                       | $ west build        |
+-------------------------+---------------------+
```

Return to the graph with `Ctrl+k` and press `Space t t` to hide the terminal.
Without a graph or enough room, the terminal floats. In [nested Neovim](docs/terminal.md#nested-neovim),
`Ctrl+/` controls the outer terminal and `Space t t` controls the inner one.

</details>

<details>
<summary><strong>Explore Zephyr source</strong> — Space z b → Space c g</summary>

From a source file, select the relevant build with `Space z b`. Place the
cursor on a symbol and press `Space c g`. Move to another symbol in the
editor and pause to update the same pane.

```text
+-----------------------------+---------------------+
| SOURCE                      | DEVICE              |
|                             | Node     uart0      |
| DEVICE_DT_GET(              | Status   okay       |
|     DT_NODELABEL(uart0))    | SOURCE   board.dts  |
+-----------------------------+---------------------+
```

For functions, **Incoming** previews calls in the caller. **Outgoing**
previews callee definitions. Press `gs` to locate the call instead.
Without a build, `Space z d` lists candidate Devicetree declarations and
overrides. See [build selection](docs/navigation.md#choose-a-build).

</details>

<details>
<summary><strong>Review a GitHub PR</strong> — Space g p → Enter → Space r s</summary>

Select a PR or open it directly with `:Octo pr edit 123`. On the PR page,
press `Space r s` to open the review.

```text
+-------------+-----------------+------------------+
| FILES       | BASE            | PR HEAD          |
| > uart.c    | int size = 16;  | int size = 32;   |
|   gpio.c    |                 |                  |
+-------------+-----------------+------------------+
```

1. Choose a line or select a range with `V`. Press `Space r c` to comment or `Space r a` to suggest code.
2. Write your feedback, press `Esc` and save with `:w`. **Pending comments stay pending until you submit the review.**
3. In the diff, press `Space r S`. Write an optional summary, then press `Esc`.
4. Press `Ctrl+a` to approve, `Ctrl+r` to request changes or `Ctrl+m` to publish comments only.

</details>

<details>
<summary><strong>Compare a GitHub PR or GitLab MR</strong> — Space g m → ID or URL → mode</summary>

Enter a number, `#123` for GitHub, `!456` for GitLab or a URL matching a
configured remote. Choose the remote or provider if prompted.

```text
+-------------+-----------------+------------------+
| FILES       | MERGE BASE      | MR HEAD          |
| > uart.c    | int size = 16;  | int size = 32;   |
|   gpio.c    |                 |                  |
+-------------+-----------------+------------------+
```

| Mode | Left pane | Right pane |
|---|---|---|
| Working tree | Request head | Local files including staged and unstaged edits |
| HEAD | Current local commit | Request head |
| Merge base | Common ancestor of local HEAD and request head | Request head |

**Merge base uses local HEAD.** To review against the target branch, start
on its up-to-date local branch. Save local edits before using Working tree.
Press `R` in FILES or a code pane to refresh. The selected file stays open
if it remains in the diff. [Fetch and authentication details](docs/github.md#compare-a-pr-or-mr-without-checkout)

</details>

<details>
<summary><strong>Resolve rebase conflicts</strong> — Space g v → select a conflicted file</summary>

During a rebase, **OURS** includes the new base and commits already replayed.
**BASE** shows the original version. **THEIRS** is the commit being replayed.

```text
+-----------------+-----------------+-----------------+
| OURS            | BASE            | THEIRS          |
+-------------+---+-----------------+-----------------+
| FILES       | MERGED                                |
+-------------+---------------------------------------+
```

1. In MERGED, move between conflicts with `]x` and `[x`.
2. Choose `Space c o` for ours or `Space c t` for theirs, or combine both by hand.
3. Save with `:w` and close with `Space g q`. Git still marks the conflict as unresolved until you stage the file.
4. Run `git status`, stage each resolved file with `git add -- <path>` and review `git diff --cached`.
5. Run `git rebase --continue` when all conflicts are resolved.

</details>

## Documentation

| Topic | Guide |
|---|---|
| Install, fonts, SSH clipboard, diagnostics, restore | [Machine setup](docs/setup.md) |
| Call graph, Follow, structs, macros, Devicetree | [Code navigation](docs/navigation.md) |
| Neovim terminal, nested Neovim, mouse copy, tmux | [Terminal and tmux](docs/terminal.md) |
| Octo reviews, Diffview, PR/MR comparison | [GitHub and Diffview](docs/github.md) |
| zoxide, `ff`, `fs`, prompt modes | [Bash](docs/shell.md) |
| Running the test suite | [Tests](tests/README.md) |
