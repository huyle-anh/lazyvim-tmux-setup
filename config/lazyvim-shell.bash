# Route this terminal's tmux commands to the dedicated inner server.
tmux() {
  local subcommand=${1:-}
  local inner_socket

  case "$subcommand" in
    a|at|att|atta|attac|attach|attach-session)
      if [[ -n "${TMUX:-}" ]] &&
        [[ $# -eq 1 || ( $# -eq 2 && "$2" == -t?* ) || ( $# -eq 3 && "$2" == -t ) ]]; then
        inner_socket=$(command tmux -L lazyvim display-message -p '#{socket_path}' 2>/dev/null)
        if [[ -n "$inner_socket" && "${TMUX%%,*}" == "$inner_socket" ]]; then
          if (( $# == 1 )); then set -- "$1" -l; fi
          command tmux -L lazyvim switch-client "${@:2}"
          return $?
        fi
      fi
      ;;
  esac

  command tmux -L lazyvim -f "${XDG_CONFIG_HOME:-$HOME/.config}/tmux/lazyvim.conf" "$@"
}
