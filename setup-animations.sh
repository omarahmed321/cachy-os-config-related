#!/usr/bin/env bash
set -euo pipefail

# Dedicated script to apply Omar's silky 240Hz + fast fade Hyprland animations
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOT_HYPR="$SCRIPT_DIR/dotfiles/hypr"

mkdir -p "$HOME/.config/hypr/animations"

if [ -f "$DOT_HYPR/animations.conf" ] && [ -f "$DOT_HYPR/animations/animations-optimized.conf" ]; then
    cp -f "$DOT_HYPR/animations.conf" "$HOME/.config/hypr/animations.conf"
    cp -f "$DOT_HYPR/animations/animations-optimized.conf" "$HOME/.config/hypr/animations/animations-optimized.conf"
else
    echo "[ERROR] Animation dotfiles not found under $DOT_HYPR!" >&2
    exit 1
fi

if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    REAL_HYPRCTL="/usr/bin/hyprctl"
    [ -x "$REAL_HYPRCTL" ] || REAL_HYPRCTL="hyprctl"
    "$REAL_HYPRCTL" reload >/dev/null 2>&1 || true
fi

echo "[OK] Silky 240Hz + fast fade Hyprland animations applied."
