#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
REPO_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
install_system=1
extra_packages=()
slack=0
for argument in "$@"; do
  case "$argument" in
    --slack) slack=1 ;;
    --slack-remove|--no-system-deps|--restore|--restore=*|--doctor|-h|--help) install_system=0 ;;
  esac
done
if ! command -v python3 >/dev/null; then
  if (( ! install_system )) || ! command -v apt-get >/dev/null; then
    echo 'Python 3 is required. Install python3 or run setup with system dependencies enabled.' >&2
    exit 1
  fi
  bootstrap_privilege=()
  if (( EUID != 0 )); then bootstrap_privilege=(sudo); fi
  "${bootstrap_privilege[@]}" apt-get update
  "${bootstrap_privilege[@]}" apt-get install -y python3
fi
if (( install_system )); then
  if (( slack )) && ! python3 -c 'import tomllib' 2>/dev/null; then
    extra_packages+=(python3-tomli)
  fi
  python3 "$REPO_DIR/scripts/setup.py" --check-args "$@"
  if ! command -v apt-get >/dev/null; then
    echo 'Automatic dependency installation supports Debian/Ubuntu. Use --no-system-deps elsewhere.' >&2
    exit 1
  fi
  privilege=()
  if (( EUID != 0 )); then privilege=(sudo); fi
  "${privilege[@]}" apt-get update
  "${privilege[@]}" apt-get install -y git curl ca-certificates tar gzip xz-utils unzip \
    python3 python3-venv tmux xclip xauth ripgrep fd-find build-essential gettext \
    cmake ninja-build vim bat "${extra_packages[@]}"
fi
# Pinned binaries (including GitHub CLI/gh for Octo) come from tools.lock.json.
exec python3 "$REPO_DIR/scripts/setup.py" "$@"
