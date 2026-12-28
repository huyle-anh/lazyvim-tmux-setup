[← README](../README.md)

# Bash commands

These commands work in interactive Bash, including tmux panes and the
[LazyVim terminal](terminal.md).

## Jump between directories

Zoxide learns directories as you visit them and ranks
matches by frequency and recency. History pickers use the installed fzf.

| Command | Action |
|---|---|
| `z zephyr` | Jump to the highest ranked remembered directory matching `zephyr` |
| `z zephyr drivers` | Match a remembered path using both keywords |
| `z` then `Tab Tab` | Use fzf to choose from all remembered directories |
| `z zephyr` then `Space Tab` | Use fzf to choose from remembered directories matching `zephyr` |

Press Enter to change directory. Esc or Ctrl+C cancels and keeps the current
directory. The database starts empty. Visit projects with `cd` first, or seed
one explicitly with `zoxide add /path/to/project`. `cd` keeps its usual Bash
behavior. After jumping, use `ff` or `fs` to search the selected project.

### Preview and complete a directory

| Keys | Action |
|---|---|
| `z` then `Tab` | List immediate child directories. Type a dot to include hidden names. |
| `Tab` again with the same input | Open an fzf dropdown of remembered paths, excluding the current directory. |
| `z dr` | Preview a matching child such as `drivers/`, falling back to a matching name from history. |
| `→` or `Ctrl+F` | Accept the preview. Press Enter to run the completed command. |
| `z dr` then `Tab` | Complete a unique match or list matches. After completion, Tab explores inside that directory. |
| `z dr` then `Space Tab` | Open history filtered by `dr` directly. |

After a 150 ms typing pause, the preview appears and stays visible while idle.
Typing more updates the suggestion.

Enter alone runs the text you typed, ignoring any preview. Suggestions work
at the end of simple `z` commands.

Setup installs a pinned [ble.sh](https://github.com/akinomyoga/ble.sh)
line editor for interactive Bash. Open a new shell after setup. To keep
Readline, set `export LAZYVIM_Z_COMPLETION=0` before the managed block in
`~/.bashrc`. If ble.sh is already loaded or the managed copy is missing
(for example after `--skip-tools`), setup leaves completion alone.
Without this completion, `zi` and `zi zephyr` open the same history picker.

Setup installs zoxide 0.11.0 from its official Linux release with SHA-256
verification. `--skip-tools` uses your existing zoxide and fzf. The pinned
zoxide requires fzf 0.51.0 or newer for interactive selection. Initialization
runs after Starship and is safe to repeat with `source ~/.bashrc`.
Zoxide stores its history under `${XDG_DATA_HOME:-$HOME/.local/share}/zoxide`.
Setup backup/restore leaves that navigation history in place.
See the [zoxide documentation](https://github.com/ajeetdsouza/zoxide#readme).

## Find files and text

| Command | Action |
|---|---|
| `ff` / `ff uart` | Find files, optionally starting with a fuzzy filename query |
| `fs` / `fs uart_init` | Search for literal text as you type |
| `ff uart drivers/` | Find files only below `drivers/` |
| `fs uart_init drivers/` | Search text only below `drivers/` |
| `fs -w uart_init drivers/` | Find the whole name `uart_init`, excluding `my_uart_init` and `uart_init_internal` |
| `fs -i UART_Init drivers/` | Search regardless of uppercase/lowercase in the query or files |
| `fs -iw UART_Init drivers/` | Combine case-insensitive and whole-word matching |
| `ff -d drivers/` / `fs -w -d drivers/` | Start an interactive search in a specific directory |

Use arrow keys to select, see a colored preview on the right, and press Enter
to open LazyVim (`nvim`) at the selected line. Esc or Ctrl+C cancels. Searches start in the
current directory, respect ignore files, and skip hidden files by default.
Lowercase queries ignore case. An uppercase letter makes the search
case-sensitive, including with `-w`. Use `-i` to always ignore case.
Empty text queries do not scan the directory. Quote queries and
directory paths containing spaces, as in `fs 'device ready' 'board sources/'`.
Whole-word matching treats letters, digits and underscores as word characters.

The helpers recognize Ubuntu's `batcat` and `fdfind` executable names.
Setup installs fzf 0.76.0 from its official release with SHA-256 verification,
ahead of any system fzf on PATH. `--skip-tools` keeps your existing fzf instead.
To use a different Vim-compatible editor, set `LAZYVIM_FIND_EDITOR` in `~/.bashrc`.

```bash
export LAZYVIM_FIND_EDITOR='vim'
```

The default is `nvim`, using your installed LazyVim configuration in a separate
editor process inside the terminal. These commands do not change LazyVim's
`Space f f` and `Space s g` shortcuts.

## Git prompt modes

The default `fast` prompt shows the Git branch, commit and merge/rebase state.
It skips Git status and added/deleted line counts to avoid scanning a large
working tree every time Bash shows a prompt. Use `full` when you want those
details back.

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
keeps its own selection. Use `prompt-git full` in a pane to change it.

In fast mode, run `git status --short` or `git diff --stat` when needed.
Setup installs `starship.toml` (fast) and generates `starship-full.toml` from
the same theme, so identity, colors and other prompt settings stay consistent.
