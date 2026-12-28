# SPDX-License-Identifier: Apache-2.0
# Only attach to an interactive terminal we manage. Leave existing ble.sh setups alone.
[[ $- == *i* && -t 0 && -t 1 && -t 2 && $TERM != dumb &&
   ! -v BASH_EXECUTION_STRING && -z ${BLE_VERSION-} &&
   ${LAZYVIM_Z_COMPLETION:-1} == 1 && -r $1 ]] || return 0
source -- "$1" --attach=none --rcfile /dev/null || return 0

bleopt highlight_syntax= highlight_filename= highlight_variable=
bleopt complete_auto_delay=150 prompt_eol_mark= exec_errexit_mark=
if [[ $TERM == *256color* ]]; then
  ble-face -s auto_complete fg=242
else
  ble-face -s auto_complete fg=cyan
fi

# Only parse plain z arguments. Leave shell expressions and quoting to Bash.
_lazyvim_z_args() {
  [[ $_ble_edit_ind == "${#_ble_edit_str}" && ( $_ble_edit_str == z || $_ble_edit_str == 'z '* ) ]] || return 1
  local text=${_ble_edit_str#z} pattern='^([[:alnum:]_./:+@,=% -]|\\ )*$'
  [[ $text =~ $pattern ]] || return 1
  text=${text//\\ /$'\034'}
  IFS=' ' read -r -a words <<< "$text"
  words=("${words[@]//$'\034'/ }")
  word=
  if (( ${#words[@]} )); then word=${words[-1]}; fi
}

# ble.sh removes the preview on normal input and accepts it with Right or Ctrl+F.
function ble/complete/auto-complete/source:lazyvim-z {
  local words word path suggestion
  _lazyvim_z_args && [[ $word && $_ble_edit_str != *' ' ]] || return 1
  if (( ${#words[@]} == 1 )); then
    for path in "$word"*/; do
      [[ -d $path ]] || continue
      printf -v suggestion '%q' "${path#"$word"}"
      [[ $path != "$word" ]] || return 1
      break
    done
  fi
  if [[ ! $suggestion && $word != */* ]]; then
    path=$(command zoxide query --exclude "$PWD" -- "${words[@]}" 2>/dev/null) || return 1
    path=${path##*/}
    [[ $path == "$word"?* ]] || return 1
    printf -v suggestion '%q' "${path#"$word"}"
  fi
  [[ $suggestion ]] || return 1
  ble/complete/auto-complete/enter h 0 "$suggestion" '' "$_ble_edit_str$suggestion"
}
ble/util/import/eval-after-load core-complete '_ble_complete_auto_source=(lazyvim-z)'

_lazyvim_z_history() {
  local target
  target=$(command zoxide query --list --exclude "$PWD" -- "${words[@]}" 2>/dev/null |
    command fzf --height=40% --layout=reverse --no-sort --no-multi --prompt='Zoxide history> ') || return 1
  [[ $target == /* && -d $target ]] || return 1
  printf -v READLINE_LINE 'z -- %q' "$target"
  READLINE_POINT=${#READLINE_LINE}
}

function ble/widget/lazyvim-z-tab {
  local words word path entry suffix
  local -a matches=()
  if ! _lazyvim_z_args; then
    if [[ $KEYMAP == vi_imap ]]; then
      ble/widget/vi_imap/complete
    else
      ble/widget/complete
    fi
    return
  fi
  if [[ $LASTWIDGET == "$WIDGET" && ${_lazyvim_z_last-} == "$_ble_edit_str" ]] ||
     [[ $word && $_ble_edit_str == *' ' ]]; then
    _lazyvim_z_last=
    ble/edit/info/default
    ble/widget/.EDIT_COMMAND _lazyvim_z_history && ble/widget/accept-line
    return
  fi
  _lazyvim_z_last=$_ble_edit_str
  if (( ${#words[@]} > 1 )); then
    ble/edit/info/show text 'Press Tab again for zoxide history'
    return
  fi
  [[ $_ble_edit_str != z ]] || ble/widget/insert-string ' '
  for path in "$word"*/; do
    [[ -d $path ]] || continue
    printf -v entry '%q' "$path"
    matches+=("$entry")
    suffix=${path#"$word"}
  done
  case ${#matches[@]} in
    0) ble/edit/info/show text 'No local matches. Tab again for zoxide history' ;;
    1) if [[ $word && $suffix ]]; then
         printf -v entry '%q' "$suffix"
         ble/widget/insert-string "$entry"
       else
         ble/edit/info/show text "${matches[0]}"
       fi ;;
    *) printf -v entry '%s  ' "${matches[@]}"
       ble/edit/info/show text "$entry" ;;
  esac
  [[ $_lazyvim_z_last != z ]] || _lazyvim_z_last='z '
}

blehook keymap_load+='ble-bind -f C-i lazyvim-z-tab; ble-bind -f TAB lazyvim-z-tab'
ble-attach
