#!/usr/bin/env bash
set -euo pipefail

# Dedicated script to apply Omar's custom rounded translucent Waybar setup dynamically on any CachyOS system
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "$SCRIPT_DIR/dotfiles/waybar" ]; then
    DOT_WAYBAR="$SCRIPT_DIR/dotfiles/waybar"
elif [ -d "$HOME/cachy-os-config-related/dotfiles/waybar" ]; then
    DOT_WAYBAR="$HOME/cachy-os-config-related/dotfiles/waybar"
else
    DOT_WAYBAR="$SCRIPT_DIR/dotfiles/waybar"
fi

mkdir -p "$HOME/.config/waybar/modules" "$HOME/.config/hyde/wallbash/Wall-Ways" "$HOME/.local/share/bin"

if [ -d "$DOT_WAYBAR" ]; then
    sed "s|/home/omar|$HOME|g" "$DOT_WAYBAR/config.jsonc" > "$HOME/.config/waybar/config.jsonc"
    # Keep battery module only on laptops (systems with BAT* power supply)
    if ! ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        sed -i 's/"battery","custom\/separator",//g' "$HOME/.config/waybar/config.jsonc"
    fi
    cp -f "$DOT_WAYBAR/style.css" "$HOME/.config/waybar/style.css"
    cp -f "$DOT_WAYBAR/style.css" "$HOME/.config/waybar/modules/style.css"
    [ -f "$DOT_WAYBAR/modules/workspaces.jsonc" ] && cp -f "$DOT_WAYBAR/modules/workspaces.jsonc" "$HOME/.config/waybar/modules/workspaces.jsonc"
    [ -f "$DOT_WAYBAR/modules/memory.jsonc" ] && cp -f "$DOT_WAYBAR/modules/memory.jsonc" "$HOME/.config/waybar/modules/memory.jsonc"
    [ -f "$DOT_WAYBAR/modules/cpu.jsonc" ] && cp -f "$DOT_WAYBAR/modules/cpu.jsonc" "$HOME/.config/waybar/modules/cpu.jsonc"
    [ -f "$DOT_WAYBAR/modules/network.jsonc" ] && cp -f "$DOT_WAYBAR/modules/network.jsonc" "$HOME/.config/waybar/modules/network.jsonc"
    [ -f "$DOT_WAYBAR/modules/bluetooth.jsonc" ] && cp -f "$DOT_WAYBAR/modules/bluetooth.jsonc" "$HOME/.config/waybar/modules/bluetooth.jsonc"
    [ -f "$DOT_WAYBAR/modules/battery.jsonc" ] && cp -f "$DOT_WAYBAR/modules/battery.jsonc" "$HOME/.config/waybar/modules/battery.jsonc"
    [ -f "$DOT_WAYBAR/waybar.dcol" ] && cp -f "$DOT_WAYBAR/waybar.dcol" "$HOME/.config/hyde/wallbash/Wall-Ways/waybar.dcol"
else
    echo "[ERROR] $DOT_WAYBAR not found!" >&2
    exit 1
fi

if [ -f "$SCRIPT_DIR/prayer_times.py" ]; then
    cp -f "$SCRIPT_DIR/prayer_times.py" "$HOME/.local/share/bin/prayer_times.py"
    chmod +x "$HOME/.local/share/bin/prayer_times.py"
fi

if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    if pgrep -x waybar >/dev/null 2>&1; then
        killall waybar || true
        sleep 0.4
    fi
    nohup waybar --config "$HOME/.config/waybar/config.jsonc" --style "$HOME/.config/waybar/style.css" >/dev/null 2>&1 &
fi

echo "[OK] Custom rounded Waybar applied."
