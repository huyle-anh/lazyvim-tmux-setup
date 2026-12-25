# LazyVim + tmux + Starship

An Ubuntu setup for C/C++ and Zephyr development in Neovim, tmux and Bash.
Use it locally, in WSL or over SSH.

[Install](#installation) · [Keyboard shortcuts](#keyboard-shortcuts) · [Common workflows](#common-workflows) ·
[Update](#update) · [Documentation](#documentation)

## Features

| Task | Start here |
|---|---|
| Read code with a [terminal below the call graph](#common-workflows) | `Space c g` → `Space t t` |
| Trace calls and inspect Zephyr configuration | [Call graph and Zephyr](#call-graph-and-zephyr) |
| Compare a GitHub PR or GitLab MR without checkout | `Space g m` in [Diffview](#git-and-diffview) |
| Comment on or approve a GitHub PR | `Space g p` → `Enter` → `\ v e` in [Octo](#github-review-with-octo) |
| Review local edits or resolve rebase conflicts | `Space g v` in [Diffview](#git-and-diffview) |

## Installation

Run setup **on the machine running Neovim**. For SSH, connect first.
Use Ubuntu 24.04 or newer with Bash, internet access and [sudo](docs/setup.md#ubuntu-without-sudo).
CI covers x86_64. ARM64 binaries are available but untested end to end.

Run these commands as your regular user. Keep the printed [backup manifest](docs/setup.md#restore-a-backup).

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

First run · [Windows and WSL](docs/setup.md#windows-and-wsl) · [Fonts](docs/setup.md#terminal-fonts) · [SSH clipboard](docs/setup.md#clipboard-over-ssh) ·
[Git identity](docs/setup.md#git-identity) · [GitHub login](docs/github.md#sign-in) · [Optional Copilot login](docs/setup.md#copilot)

## Keyboard shortcuts

[Editor](#editor-and-search) · [Navigation](#code-navigation) · [Zephyr](#call-graph-and-zephyr) ·
[Terminal](#terminal-and-tmux) · [Diffview](#git-and-diffview) · [Octo](#github-review-with-octo) · [Bash](#shell-and-starship)

Start in Normal mode (`Esc`). Press spaced keys in sequence. For `\ v e`,
press backslash, then `v`, then `e`. Hold Ctrl for combinations like `Ctrl+g`.
Uppercase letters matter.

### Editor and search

| Keys | Action |
|---|---|
| `Space f f` / `Space s g` | Find files / search project text |
| `Ctrl+w p` | Return to the previous window |
| Left drag and release | Copy selected text in the editor or inspection pane |

### Code navigation

| On a function name | Destination |
|---|---|
| `g a i` | Pick a call site in a caller |
| `g a o` | Pick a callee definition |
| `Space c g` | Show incoming and outgoing calls in a reusable right pane |

### Call graph and Zephyr

| Where | Keys | Action |
|---|---|---|
| Source | `Space z b` | Select a build for clangd, Kconfig and Devicetree |
| Source | `Space c g` | Inspect a function, struct, macro, `CONFIG_*` option or device |
| Source | `Space d t` | Jump to a Devicetree node or property |
| Inspector | `f` / `r` / `q` | Toggle Follow / refresh / close |
| Inspector | `Tab` / `Shift+Tab` | Next / previous actionable row |
| Inspector | `l` / `h` | Expand / collapse or move to parent |
| Inspector | `Enter` | Open the previewed location or toggle a section heading |
| Call graph | `gd` / `gs` | Open the definition / choose a call site |

### Terminal and tmux

| Where | Keys | Action |
|---|---|---|
| Outer editor or terminal | `Ctrl+/` | Show, focus or hide the outer terminal |
| Editor or inspector | `Space t t` | Toggle this editor's terminal, including in nested Neovim |
| Terminal | `F6` | Toggle fullscreen |
| Stacked panes | `Ctrl+k` / `Ctrl+j` | Move up to the graph / down to the terminal |
| LazyVim tmux | Backtick twice | Switch between the last two windows in this session |
| LazyVim tmux | Backtick then `Tab` | Switch between the last two sessions |
| LazyVim tmux | Backtick then `c` / `d` | Create a window / detach |
| LazyVim tmux | Backtick then `%` / `"` | Split left/right or top/bottom |
| LazyVim tmux | Backtick then an arrow | Move between panes |

### Git and Diffview

| Where | Keys | Action |
|---|---|---|
| Editor | `Space g m` | Fetch and compare a GitHub PR or GitLab MR |
| Editor | `Space g v` | Open staged and unstaged changes or conflicts |
| Editor | `Space g V` / `Space g H` | File history / repository history |
| Editor | `Space g d` / `Space g D` | Diff picker / current file diff |
| PR/MR comparison | `R` | Fetch the latest revision and refresh the same tab |
| Diffview | `Space h` / `Space e` | Toggle / focus the file panel |
| Diffview | `]q` / `[q` | Next / previous changed file |
| Diff pane | `]c` / `[c` | Next / previous change |
| MERGED | `]x` / `[x` | Next / previous conflict |
| MERGED | `Space c o` / `Space c t` | Choose ours / theirs at the cursor |
| Diffview | `Space g q` | Close the current Diffview tab |

### GitHub review with Octo

Run `gh auth login` once where Neovim runs. **Check the active pane**
before using `\ v s`. Its action changes when you enter the review diff.

| Where | Keys | Action |
|---|---|---|
| Editor | `Space g p` / `Space g i` | List pull requests / issues |
| Editor | `Space g P` | Open Octo search |
| PR or issue list | Type / `Ctrl+g` | Filter loaded items / search GitHub |
| PR or issue list | `Ctrl+l` / `Enter` | Load 100 more items / open selection |
| PR page | `\ v e` | Start or resume a review |
| PR page | `\ v s` / `\ v r` | Start a new review / resume a pending one |
| Review diff | `\ b` / `\ e` | Toggle / focus the file list |
| Review diff | `]q` / `[q` | Next / previous file |
| Review diff | `\ Space` / `]u` | Toggle viewed status / jump to next unviewed file |
| Review diff | `\ c a` / `\ s a` | Comment / suggest a change on a line or selection |
| Review diff | `]t` / `[t` | Next / previous thread |
| Thread | `\ c r` / `\ r t` / `\ r T` | Reply / resolve / reopen |
| Review diff or file list | `\ v s` / `Ctrl+c` | Open submission window / close review tab |
| Submission window | `Ctrl+a` / `Ctrl+r` / `Ctrl+m` | Approve / request changes / submit comments |

### Shell and Starship

| Bash command | Action |
|---|---|
| `z zephyr` / `zi` | Jump to a known directory / choose one with fzf |
| `ff uart` / `fs uart_init` | Find files by name / search file contents |
| `prompt-git` | Show the current prompt mode |
| `prompt-git fast` | Show branch, commit and Git operation state (default) |
| `prompt-git full` | Also show file status and added/deleted line counts |

## Common workflows

<details>
<summary><strong>Read code and open a terminal</strong> — Space c g → Space t t</summary>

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
cursor on a symbol and press `Space c g`. Follow starts on. Move to another
symbol in the editor and pause to update the same pane.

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
Without a build, `Space d t` lists candidate Devicetree declarations and
overrides. See [build selection](docs/navigation.md#choose-a-build).

</details>

<details>
<summary><strong>Review a GitHub PR</strong> — Space g p → Enter → \ v e</summary>

Select a PR or open it directly with `:Octo pr edit 123`. On the PR page,
press `\ v e` to open the review.

```text
+-------------+-----------------+------------------+
| FILES       | BASE            | PR HEAD          |
| > uart.c    | int size = 16;  | int size = 32;   |
|   gpio.c    |                 |                  |
+-------------+-----------------+------------------+
```

1. Choose a line or select a range with `V`. Press `\ c a` to comment or `\ s a` to suggest code.
2. Write your feedback, press `Esc` and save with `:w`. **Pending comments stay pending until you submit the review.**
3. In the diff, press `\ v s`. Write an optional summary, then press `Esc`.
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

## Update

From the cloned setup repository, run the following commands.

```bash
git pull --ff-only
./setup.sh
source ~/.bashrc
hash -r
./setup.sh --doctor
```

Restart Neovim. In existing LazyVim tmux sessions, press backtick then `r`
to reload bindings. Run `./setup.sh --doctor` alone for a read-only check.

## Documentation

[Machine setup](docs/setup.md) · [Code navigation](docs/navigation.md) · [Terminal and tmux](docs/terminal.md) ·
[GitHub and Diffview](docs/github.md) · [Bash](docs/shell.md) · [Tests](tests/README.md)

[Diagnostics](docs/setup.md#diagnostics) · [Restore a backup](docs/setup.md#restore-a-backup)
