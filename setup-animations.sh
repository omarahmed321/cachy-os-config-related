#!/usr/bin/env bash
set -euo pipefail

# Standalone script to apply Omar's Smooth Zero-Lag Hyprland animations on any CachyOS system
mkdir -p "$HOME/.config/hypr/animations"

cat << 'EOF' > "$HOME/.config/hypr/animations/animations-smooth.conf"
# -----------------------------------------------------
# name "Smooth"  — crisp, zero-lag 240Hz open/close/move/layer switch
# speed unit = 100ms
# -----------------------------------------------------

animations {
    enabled = true

    # Snappy silky curves (zero sluggish drag)
    bezier = smoothOut,  0.12, 0.96, 0.20, 1.0
    bezier = smoothMove, 0.16, 1.0,  0.30, 1.0
    bezier = fadeEase,   0.18, 1.0,  0.32, 1.0
    bezier = linear,     0, 0, 1, 1

    # Windows: fast & fluid
    animation = windowsIn,   1, 2.2, smoothOut,  popin 90%
    animation = windowsOut,  1, 1.5, smoothOut,  popin 90%
    animation = windowsMove, 1, 2.2, smoothMove, slide

    # Fades
    animation = fadeIn,         1, 1.8, smoothOut
    animation = fadeOut,        1, 1.4, smoothOut
    animation = fadeSwitch,     1, 1.5, fadeEase
    animation = fadeShadow,     1, 1.5, fadeEase
    animation = fadeDim,        1, 1.5, fadeEase
    animation = fadeLayersIn,   1, 1.1, fadeEase
    animation = fadeLayersOut,  1, 0.85, fadeEase

    # Layers (rofi, waybar, notifications, logout) — instant smooth fade
    animation = layersIn,  1, 1.1, fadeEase, fade
    animation = layersOut, 1, 0.85, fadeEase, fade

    # Workspaces — snappy zero-lag slide
    animation = workspaces,       1, 2.2, smoothOut, slide
    animation = specialWorkspace, 1, 2.0, smoothOut, slidefadevert 15%

    # Borders are 0px — skip their animations to save redraws
    animation = border, 0, 1, linear
    animation = borderangle, 0, 1, linear
}
EOF

cat << 'EOF' > "$HOME/.config/hypr/animations.conf"
# ▄▀█ █▄░█ █ █▀▄▀█ ▄▀█ ▀█▀ █ █▀█ █▄░█
# █▀█ █░▀█ █ █░▀░█ █▀█ ░█░ █ █▄█ █░▀█
#
# See https://wiki.hyprland.org/Configuring/Animations/
# this file can be edited manually or use animation selector to select animations

# disable animations while in hyprpicker and selection screenshot
layerrule = no_anim 1, match:namespace hyprpicker
layerrule = no_anim 1, match:namespace selection

source = $HOME/.config/hypr/animations/animations-smooth.conf
EOF

if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    REAL_HYPRCTL="/usr/bin/hyprctl"
    [ -x "$REAL_HYPRCTL" ] || REAL_HYPRCTL="hyprctl"
    "$REAL_HYPRCTL" reload >/dev/null 2>&1 || true
fi

echo "[OK] Smooth Zero-Lag Hyprland animations applied."
