# SPDX-License-Identifier: Apache-2.0
# Use the shell's tmux command so LazyVim lists only its dedicated server.
_lazyvim_show_tmux_sessions() {
  local sessions

  if [[ $- != *i* || ! -t 1 || -n "${TMUX:-}" ||
        "${_LAZYVIM_TMUX_SESSIONS_PID:-}" == "$BASHPID" ]]; then
    return
  fi
  _LAZYVIM_TMUX_SESSIONS_PID=$BASHPID

  if ! command -v tmux >/dev/null 2>&1; then
    printf 'Tmux is not installed.\n'
    return
  fi
  if sessions=$(tmux list-sessions -F $'#{session_name}\t#{session_windows}\t#{?session_attached,attached,detached}' 2>/dev/null) &&
     [[ -n "$sessions" ]]; then
    printf '%s\n' "$sessions" | lazyvim-tmux-session-table
  else
    printf 'Tmux sessions: none\n'
  fi
}

_lazyvim_show_tmux_sessions
unset -f _lazyvim_show_tmux_sessions
