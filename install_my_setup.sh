#!/usr/bin/env bash
#===============================================================================
#   Safe Wrapper -> delegates to the maintained, dynamic restore_my_setup.sh
#   (Supports --check / --update / --dry-run / -y and full fresh-machine install)
#   Repo: https://github.com/omarahmed321/cachy-os-config-related
#===============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "$SCRIPT_DIR/restore_my_setup.sh" ]; then
    echo "[ERROR] restore_my_setup.sh not found in $SCRIPT_DIR" >&2
    exit 1
fi

exec bash "$SCRIPT_DIR/restore_my_setup.sh" "$@"
