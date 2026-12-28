# LazyVim + tmux + Starship

An Ubuntu setup for C/C++ and Zephyr development in Neovim, tmux and Bash.
Use it locally, in WSL or over SSH.

[Install](#installation) · [Keyboard shortcuts](#keyboard-shortcuts) · [Common workflows](#common-workflows) ·
[Update](#update) · [Documentation](#documentation)

## Shortcut groups

Press `Esc`, then `Space` and pause to see which-key. Type each key in
sequence. Uppercase letters matter. `Space ?` lists shortcuts for the current buffer.

| Prefix | Group | Common actions |
|---|---|---|
| `Space g` | [Git & Diffview](#space-g--git--diffview) | `Space g v` local diff · `Space g m` PR/MR diff · `Space g p` GitHub PRs |
| `Space r` | [Review in Octo](#space-r--github-review) | `Space r s` start · `Space r c` comment · `Space r S` open submission |
| `Space c` | [Code](#space-c--code) | `Space c g` call graph and symbol inspector |
| `Space z` | [Zephyr](#space-z--zephyr) | `Space z b` select build · `Space z d` jump to Devicetree |
| `Space t` | [Terminal](#space-t--terminal-and-tmux) | `Space t t` toggle this editor's terminal |
| `Space f` | [Find](#space-f-and-space-s--find-and-search) | `Space f f` find files |
| `Space s` | [Search](#space-f-and-space-s--find-and-search) | `Space s g` search project text |
| `Space b` | [Buffers](#space-b-and-space-w--buffers-and-windows) | `Space b b` switch back · `Space b d` close buffer |
| `Space w` | [Windows](#space-b-and-space-w--buffers-and-windows) | `Space w m` toggle zoom · `Space w d` close window |
| `g` | [Code navigation](#g--code-navigation) | `g a i` incoming calls · `g a o` outgoing calls |
| Backtick | [tmux](#backtick--tmux) | Press twice to switch windows or follow with `Tab` to switch sessions |

**[Read code with a terminal below the graph](#common-workflows)** · `Space c g` → `Space t t`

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

[Git operations](#git-operations) · [Diff and history](#diff-and-history) · [GitHub](#github) · [Octo review](#space-r--github-review) · [Bash](#shell-and-starship)

### Space f and Space s — Find and search

| Keys | Action |
|---|---|
| `Space f f` / `Space s g` | Find files / search project text |
| `Space e` | Open the file explorer in the editor |
| Left drag and release | Copy selected text in the editor or inspection pane |

### Space b and Space w — Buffers and windows

| Keys | Action |
|---|---|
| `Space b b` | Switch to the previous buffer |
| `Space b d` | Close the current buffer |
| `Space w m` | Toggle window zoom |
| `Space w d` | Close the current window |
| `Ctrl+w p` | Return to the previous window |

### g — Code navigation

With a language server that supports call hierarchy, place the cursor on
a function name. These keys start with `g` directly, without `Space`.

| Keys | Action |
|---|---|
| `g a i` | Pick a call site in a caller |
| `g a o` | Pick a callee definition |

### Space c — Code

Press **`Space c g`** to open the call graph and symbol inspector. Follow
starts on. Move the cursor between functions, variables, structs and macros
to update the same pane.

| In the inspector | Action |
|---|---|
| `f` / `r` / `q` | Pin or resume Follow / refresh / close |
| `Tab` / `Shift+Tab` | Next / previous actionable row |
| `l` / `h` | Expand / collapse or move to parent |
| `Enter` | Open the previewed location or toggle a section heading |
| `gd` / `gs` | Open the definition / choose a call site |

### Space z — Zephyr

| Keys | Action |
|---|---|
| `Space z b` | Select a build for clangd, Kconfig and Devicetree |
| `Space z d` | Jump to a Devicetree node or property |
| `Space c g` | Inspect `CONFIG_*` values, devices or initialization details |

`Space d t` remains a Devicetree alias when `nvim-dap` is absent.

### Space t — Terminal and tmux

| Keys | Action |
|---|---|
| `Space t t` | Toggle this editor's terminal, including in nested Neovim |
| `Space c g` → `Space t t` | Open a terminal below the graph when space permits |
| `Ctrl+/` | Show, focus or hide the outer terminal |
| `F6` | Toggle terminal fullscreen |
| `Ctrl+k` / `Ctrl+j` | Move up to the graph / down to the terminal |

### Backtick — tmux

| Keys | Action |
|---|---|
| Backtick twice | Switch between the last two windows in this session |
| Backtick then `Tab` | Switch between the last two sessions |
| Backtick then `c` / `d` | Create a window / detach |
| Backtick then `%` / `"` | Split left/right or top/bottom |
| Backtick then an arrow | Move between panes |

### Space g — Git & Diffview

#### Git operations

| Keys | Action |
|---|---|
| `Space g s` | Open Git status |
| `Space g S` | Browse Git stashes |

#### Diff and history

| Keys | Action |
|---|---|
| **`Space g v`** | Open staged and unstaged changes or resolve conflicts |
| **`Space g m`** | Compare a GitHub PR or GitLab MR without checkout |
| `Space g d` / `Space g D` | Diff picker / current file diff |
| `Space g V` / `Space g H` | File history / repository history |
| `Space g q` | Close the current Diffview or Octo review tab |

In both Diffview and Octo review, press `Space h` to toggle the file list
or `Space e` to focus it. Use `]q` / `[q` for files and `]c` / `[c` for changes.

In a `Space g m` comparison, `R` fetches the latest revision. In Octo's
file panel, `R` redraws the existing list. See [rebase conflicts](docs/github.md#resolve-rebase-conflicts)
for the four-way layout.

#### GitHub

| Keys | Action |
|---|---|
| `Space g p` / `Space g P` | List / search GitHub pull requests |
| `Space g i` / `Space g I` | List / search GitHub issues |

To comment or approve, select a PR with `Enter` and switch to the [review keys](#space-r--github-review).

### Space r — GitHub review

Run `gh auth login` once on the machine running Neovim. Open `Space g p`,
press `Enter` on a PR, then `Space r s`. The review menu follows the active
Octo pane. [Original Octo keys](docs/github.md#review-a-pull-request) still work.

| Keys | Where | Action |
|---|---|---|
| `Space r s` | PR page | Start or resume review |
| `Space r c` | PR, diff or thread | Add a comment |
| `Space r a` | Diff or thread | Suggest a change |
| `Space r r` | PR or thread | Reply |
| `Space r t` / `Space r T` | PR or thread | Resolve / reopen a thread |
| `Space r v` | Diff or file list | Mark file viewed or unviewed |
| `Space r S` | Diff or file list | Open the submission window |

In the diff, select lines with `V` before commenting or suggesting a change.
Save with `:w`. **`Space r S` opens the form.** Press `Esc` in the form, then
`Ctrl+a` to approve, `Ctrl+r` to request changes or `Ctrl+m` to publish comments.

### Shell and Starship

| Bash command | Action |
|---|---|
| `z` then `Tab` / `Tab Tab` | List child directories / open zoxide history in fzf |
| `z dr` then `→` | Accept the inline suggestion, such as `drivers/` |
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
