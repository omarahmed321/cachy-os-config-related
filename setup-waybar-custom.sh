#!/usr/bin/env bash
set -euo pipefail

# Dedicated script to apply Omar's custom rounded translucent Waybar setup
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOT_WAYBAR="$SCRIPT_DIR/dotfiles/waybar"

mkdir -p "$HOME/.config/waybar" "$HOME/.config/hyde/wallbash/Wall-Ways"

if [ -d "$DOT_WAYBAR" ]; then
    cp -f "$DOT_WAYBAR/config.jsonc" "$HOME/.config/waybar/config.jsonc"
    cp -f "$DOT_WAYBAR/style.css" "$HOME/.config/waybar/style.css"
    [ -f "$DOT_WAYBAR/waybar.dcol" ] && cp -f "$DOT_WAYBAR/waybar.dcol" "$HOME/.config/hyde/wallbash/Wall-Ways/waybar.dcol"
else
    echo "[ERROR] $DOT_WAYBAR not found!" >&2
    exit 1
fi

if pgrep -x waybar >/dev/null 2>&1; then
    killall waybar || true
    sleep 0.4
fi

nohup waybar --config "$HOME/.config/waybar/config.jsonc" --style "$HOME/.config/waybar/style.css" >/dev/null 2>&1 &
echo "[OK] Custom rounded Waybar applied and restarted."
