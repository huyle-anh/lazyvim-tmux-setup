# SPDX-License-Identifier: Apache-2.0
# Switch configuration without adding another per-prompt hook.
prompt-git() {
  if [[ $# -eq 0 ]]; then
    printf '%s\n' "${LAZYVIM_PROMPT_GIT:-fast}"
    return
  fi
  if [[ $# -ne 1 || ( "$1" != fast && "$1" != full ) ]]; then
    printf 'Usage: prompt-git [fast|full]\n' >&2
    return 2
  fi

  local mode=$1
  local config_root="${XDG_CONFIG_HOME:-$HOME/.config}"
  local prompt_config="$config_root/starship.toml"
  if [[ "$mode" == full ]]; then
    prompt_config="$config_root/starship-full.toml"
  fi
  if [[ ! -r "$prompt_config" ]]; then
    printf 'Prompt configuration missing: %s; rerun setup.\n' "$prompt_config" >&2
    return 1
  fi
  export LAZYVIM_PROMPT_GIT="$mode"
  export STARSHIP_CONFIG="$prompt_config"
}

# Keep the selection when re-sourcing Bash or starting a child shell.
if ! prompt-git "${LAZYVIM_PROMPT_GIT:-fast}"; then
  prompt-git fast
fi
