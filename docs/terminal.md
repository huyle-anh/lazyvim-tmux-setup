[← README](../README.md)

# LazyVim terminal and tmux

## Open a terminal

Press **Ctrl+/** in the editor to open a floating Bash terminal. Press
it again in the terminal to hide it. The shell and its jobs keep running.

| Keys | Action |
|---|---|
| `Ctrl+/` | Show or focus the terminal, or hide it when focused |
| `Space t t` | Toggle this editor's terminal from Normal mode |
| `Space f t` / `Space f T` | Open at the project root / current directory |
| `F6` | Toggle fullscreen and restore the previous size |
| `Ctrl+\` then `Ctrl+N` | Enter terminal Normal mode in the outer editor |
| `Enter` | Resume terminal input from terminal Normal mode |

## Work beside the call graph

Open [the call graph](navigation.md) with **Space c g**, then press **Ctrl+/**.
Only the right column splits. Hiding the terminal restores the graph height.

```text
┌───────────────────────┬─────────────────┐
│                       │ Call graph      │
│                       │                 │
│ Editor                ├─────────────────┤
│                       │ Terminal        │
│                       │                 │
└───────────────────────┴─────────────────┘
```

Use **Ctrl+k** to move up to the graph and **Ctrl+j** to return.
If the current tab has no graph or too little room, the terminal floats.
**Space f t** and **Space f T** keep their usual layout.

## Nested Neovim

When running Neovim inside another Neovim terminal, **Ctrl+/** still
controls the outer terminal. Use **Space t t** in the inner editor or
call graph to open its own terminal. It floats or splits below the graph
just like **Ctrl+/**. To hide it, click back into the inner editor or
graph and press **Space t t** again. Shell input stays unchanged.

Vim and Git editors inside the terminal handle Esc, `:w` and `:wq` themselves.

## Mouse copy

In editor buffers, drag with the left mouse button and release to copy the
selection automatically. This applies to code, Markdown, text and other files,
including selections across lines. The **Space c g** pane also supports
copying tree text and symbol details this way. Right-aligned location hints
are virtual text and are excluded. Copying leaves the editor in Normal mode
without changing the file. A plain click only moves the cursor.
Copying editor or terminal text over SSH requires
[X11 forwarding](setup.md#clipboard-over-ssh).

## tmux inside LazyVim

LazyVim uses a dedicated tmux server called `lazyvim`. A new Bash shell
outside tmux lists sessions on its own server once. An empty list means
that server has no sessions. Opening a shell does not attach it to tmux.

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

For example, after switching from window 2 to 3, double backtick returns to 2.
Reopening an attached terminal with **Ctrl+/** selects window 1 if it
exists. Double backtick returns to the previously active window. If the
session has no window 1, the current window stays selected.

Ctrl+A remains a secondary prefix. With nested tmux, it may need to be sent twice.
Outer tmux retains Ctrl+B/Ctrl+A.

Sessions use the separate `lazyvim` server and survive closing Neovim. From an
outside terminal, use `tmux -L lazyvim ls` or `tmux -L lazyvim attach -t work`.
