# Route this terminal's tmux commands to the dedicated inner server.
tmux() {
  local subcommand=${1:-}
  local inner_socket

  case "$subcommand" in
    attach|attach-session)
      if [[ -n "${TMUX:-}" ]] &&
        [[ $# -eq 1 || ( $# -eq 3 && "$2" == -t ) ]]; then
        inner_socket=$(command tmux -L lazyvim display-message -p '#{socket_path}' 2>/dev/null)
        if [[ -n "$inner_socket" && "${TMUX%%,*}" == "$inner_socket" ]]; then
          command tmux -L lazyvim switch-client "${@:2}"
          return $?
        fi
      fi
      ;;
  esac

  command tmux -L lazyvim -f "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/lazyvim.conf" "$@"
}
export -f tmux
