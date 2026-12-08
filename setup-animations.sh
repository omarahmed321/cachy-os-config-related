#!/usr/bin/env bash
set -euo pipefail

# Standalone script to apply Omar's Smooth Hyprland animations on any CachyOS system
mkdir -p "$HOME/.config/hypr/animations"

cat << 'EOF' > "$HOME/.config/hypr/animations/animations-smooth.conf"
# -----------------------------------------------------
# name "Smooth"  — consistent, fluid open/close/move
# speed unit = 100ms
# -----------------------------------------------------

animations {
    enabled = true

    # Curves
    bezier = smoothOut,  0.16, 1, 0.3, 1
    bezier = smoothIn,   0.7, 0, 0.84, 0
    bezier = smoothMove, 0.25, 1, 0.5, 1
    bezier = wsSmooth,   0.22, 1, 0.36, 1
    bezier = fadeEase,   0.22, 1, 0.36, 1
    bezier = linear,     0, 0, 1, 1

    # Windows: open / close / move / resize
    animation = windowsIn,   1, 4.5, smoothOut,  popin 85%
    animation = windowsOut,  1, 3.0, smoothOut,  popin 85%
    animation = windowsMove, 1, 4.0, smoothMove, slide

    # Fades
    animation = fadeIn,         1, 4.0, smoothOut
    animation = fadeOut,        1, 3.0, smoothOut
    animation = fadeSwitch,     1, 4.0, fadeEase
    animation = fadeShadow,     1, 4.0, fadeEase
    animation = fadeDim,        1, 4.0, fadeEase
    animation = fadeLayersIn,   1, 3.5, smoothOut
    animation = fadeLayersOut,  1, 2.5, smoothOut

    # Layers (rofi, waybar, notifications, logout)
    animation = layersIn,  1, 3.5, smoothOut, popin 90%
    animation = layersOut, 1, 2.5, smoothOut, popin 90%

    # Workspaces
    animation = workspaces,       1, 5.5, wsSmooth, slide
    animation = specialWorkspace, 1, 5.0, wsSmooth, slidefadevert 20%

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

echo "[OK] Smooth Hyprland animations applied."
