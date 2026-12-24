#!/usr/bin/env bash
set -euo pipefail

#===============================================================================
#   CachyOS + Hyprland All-In-One Setup & Control Center (setup.sh)
#   Dynamic across any Arch/CachyOS machine (AMD / Intel / NVIDIA, any monitor)
#   Repo: https://github.com/omarahmed321/cachy-os-config-related
#===============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
RED='\033[0;31m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

# Detect hardware dynamically
detect_env() {
    GPU_VENDOR="Unknown"
    if command -v lspci >/dev/null 2>&1; then
        if lspci | grep -qiE "(VGA|3D|Display).*NVIDIA"; then
            GPU_VENDOR="NVIDIA"
        elif lspci | grep -qiE "(VGA|3D|Display).*(AMD|ATI)"; then
            GPU_VENDOR="AMD"
        elif lspci | grep -qiE "(VGA|3D|Display).*Intel"; then
            GPU_VENDOR="Intel"
        fi
    fi
    IS_HYPRLAND="no"
    [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && IS_HYPRLAND="yes"
    IS_LAPTOP="no"
    DEVICE_TYPE="Desktop"
    if ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
        IS_LAPTOP="yes"
        DEVICE_TYPE="Laptop"
    fi
}

run_waybar() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Translucent Waybar (Real App Icons + Sleek Pills)...${NC}"
    bash "$SCRIPT_DIR/setup-waybar-custom.sh"
}

run_dunst() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Borderless Frosted Glass Notifications (Dunst + Wallbash)...${NC}"
    python3 "$SCRIPT_DIR/setup-notifications-theme.py" --auto
    if [ -f "$HOME/.config/dunst/dunst.conf" ] && [ -f "$HOME/.config/dunst/wallbash.conf" ] && command -v envsubst >/dev/null 2>&1; then
        envsubst < "$HOME/.config/dunst/dunst.conf" > "$HOME/.config/dunst/dunstrc"
        envsubst < "$HOME/.config/dunst/wallbash.conf" >> "$HOME/.config/dunst/dunstrc"
        pkill -x dunst 2>/dev/null || true
        sleep 0.2
        if [ "$IS_HYPRLAND" = "yes" ]; then
            /usr/bin/hyprctl eval 'hl.exec_cmd("dunst")' >/dev/null 2>&1 \
                || /usr/bin/hyprctl dispatch exec "dunst" >/dev/null 2>&1 \
                || nohup dunst >/dev/null 2>&1 &
        else
            nohup dunst >/dev/null 2>&1 &
        fi
    fi
    echo -e "${GREEN}[OK] Notifications configured.${NC}"
}

run_animations() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Smooth Hyprland Animations (Silky Workspace Slide)...${NC}"
    bash "$SCRIPT_DIR/setup-animations.sh"
    if [ -f "$HOME/.config/hypr/userprefs.conf" ]; then
        sed -i 's/bezier = silky, .*/bezier = silky, 0.2, 0.9, 0.2, 1.0/' "$HOME/.config/hypr/userprefs.conf" || true
        sed -i 's/animation = workspaces, 1, [0-9.]*, silky, slide/animation = workspaces, 1, 4.6, silky, slide/' "$HOME/.config/hypr/userprefs.conf" || true
    fi
    [ "$IS_HYPRLAND" = "yes" ] && hyprctl reload >/dev/null 2>&1 || true
    echo -e "${GREEN}[OK] Smooth animations applied.${NC}"
}

run_fast_boot() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Fast Boot, Fast Shutdown & Anti-Stutter (${GPU_VENDOR})...${NC}"
    bash "$SCRIPT_DIR/setup-fast-boot-shutdown.sh"
}

run_keyboard_clipboard() {
    echo -e "\n${CYAN}${BOLD}[+] Configuring Arabic Keyboard & Clipboard...${NC}"
    [ -f "$SCRIPT_DIR/setup_arabic_keyboard.sh" ] && bash "$SCRIPT_DIR/setup_arabic_keyboard.sh"
    [ -f "$SCRIPT_DIR/setup_clipboard.sh" ] && bash "$SCRIPT_DIR/setup_clipboard.sh"
}

run_zen_theme() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Zen Browser Theme...${NC}"
    [ -f "$SCRIPT_DIR/setup-zen-browser-theme.sh" ] && bash "$SCRIPT_DIR/setup-zen-browser-theme.sh"
}

run_task_manager() {
    echo -e "\n${CYAN}${BOLD}[+] Setting up Task Manager CLI & GUI...${NC}"
    [ -f "$SCRIPT_DIR/setup-task-manager.sh" ] && bash "$SCRIPT_DIR/setup-task-manager.sh"
}

run_display_tools() {
    echo -e "\n${CYAN}${BOLD}Display & Screen Tools:${NC}"
    echo -e "  1) Windows-Style Display Settings & Monitor Layout GUI (Drag, Identify, Rotate, Hz)"
    echo -e "  2) nwg-displays (Visual Monitor Manager for Hyprland)"
    echo -e "  3) Hyprland Display Settings GUI"
    echo -e "  4) Nightlight GUI"
    echo -e "  5) SDDM Screen Config"
    echo -e "  0) Back"
    read -rp "Choose: " sub
    case "${sub:-0}" in
        1) python3 "$SCRIPT_DIR/monitor-layout-gui.py" & ;;
        2) command -v nwg-displays >/dev/null 2>&1 && (nwg-displays &) || echo -e "${YELLOW}Install first: sudo pacman -S nwg-displays${NC}" ;;
        3) python3 "$SCRIPT_DIR/hypr-display-settings.py" & ;;
        4) python3 "$SCRIPT_DIR/nightlight-gui.py" & ;;
        5) bash "$SCRIPT_DIR/setup-sddm-screen.sh" ;;
        *) ;;
    esac
}

run_fav_preset() {
    echo -e "\n${CYAN}${BOLD}[+] Applying Omar's Favorite Preset...${NC}"
    run_waybar
    run_dunst
    run_animations
    if [ -f "$SCRIPT_DIR/background-for-me.jpg" ] && command -v swwwallpaper.sh >/dev/null 2>&1; then
        swwwallpaper.sh -s "$SCRIPT_DIR/background-for-me.jpg" >/dev/null 2>&1 || true
    fi
    echo -e "${GREEN}${BOLD}[OK] Favorite preset applied!${NC}"
}

run_full_restore() {
    echo -e "\n${YELLOW}${BOLD}[!] Running Full System Restore (restore_my_setup.sh)...${NC}"
    bash "$SCRIPT_DIR/restore_my_setup.sh"
}

run_ui_polish() {
    echo -e "\n${CYAN}${BOLD}[+] Applying UI Polish (Rofi Glass, Super+V Thumbnails, GTK/Kvantum Glass Menus, Dolphin)...${NC}"
    # 1. Fixed HyDE helper scripts (fractional scale safe cliphist, wallpaper/theme/logout selectors)
    if [ -d "$SCRIPT_DIR/dotfiles/bin" ]; then
        mkdir -p "$HOME/.local/share/bin"
        for f in "$SCRIPT_DIR/dotfiles/bin/"*; do
            [ -f "$f" ] || continue
            cp -f "$f" "$HOME/.local/share/bin/$(basename "$f")"
            chmod +x "$HOME/.local/share/bin/$(basename "$f")"
        done
    fi
    # 2. Rofi frosted glass (no hardcoded dark leaf wallpaper)
    if [ -d "$SCRIPT_DIR/dotfiles/rofi" ]; then
        mkdir -p "$HOME/.config/rofi/styles" "$HOME/.config/hyde/wallbash/Wall-Dcol"
        [ -f "$SCRIPT_DIR/dotfiles/rofi/styles/style_5.rasi" ] && cp -f "$SCRIPT_DIR/dotfiles/rofi/styles/style_5.rasi" "$HOME/.config/rofi/styles/style_5.rasi"
        [ -f "$SCRIPT_DIR/dotfiles/rofi/clipboard.rasi" ] && cp -f "$SCRIPT_DIR/dotfiles/rofi/clipboard.rasi" "$HOME/.config/rofi/clipboard.rasi"
        [ -f "$SCRIPT_DIR/dotfiles/rofi/rofi.dcol" ] && cp -f "$SCRIPT_DIR/dotfiles/rofi/rofi.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/rofi.dcol"
    fi
    # 3. GTK3/GTK4 calm dark-green selection & glassmorphism menus/popovers
    if [ -d "$SCRIPT_DIR/dotfiles/gtk" ]; then
        mkdir -p "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk"
        [ -f "$SCRIPT_DIR/dotfiles/gtk/gtk3.dcol" ] && cp -f "$SCRIPT_DIR/dotfiles/gtk/gtk3.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk3.dcol"
        [ -f "$SCRIPT_DIR/dotfiles/gtk/gtk4.dcol" ] && cp -f "$SCRIPT_DIR/dotfiles/gtk/gtk4.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk4.dcol"
    fi
    # 4. Dolphin Office icons, dark glass toolbar/menus, disable Qt AnimateMenu
    if [ -d "$SCRIPT_DIR/dotfiles/dolphin" ]; then
        mkdir -p "$HOME/.config/qt6ct" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum"
        [ -f "$SCRIPT_DIR/dotfiles/dolphin/dolphinrc" ] && cp -f "$SCRIPT_DIR/dotfiles/dolphin/dolphinrc" "$HOME/.config/dolphinrc"
        [ -f "$SCRIPT_DIR/dotfiles/dolphin/qt6ct.conf" ] && cp -f "$SCRIPT_DIR/dotfiles/dolphin/qt6ct.conf" "$HOME/.config/qt6ct/qt6ct.conf"
        [ -f "$SCRIPT_DIR/dotfiles/dolphin/kvconfig.dcol" ] && cp -f "$SCRIPT_DIR/dotfiles/dolphin/kvconfig.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvconfig.dcol"
        [ -f "$SCRIPT_DIR/dotfiles/dolphin/kvantum.dcol" ] && cp -f "$SCRIPT_DIR/dotfiles/dolphin/kvantum.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvantum.dcol"
    fi
    # Re-apply wallbash color generation if available so live GTK/Kvantum/Rofi themes update immediately
    if [ -x "$HOME/.local/share/bin/swwwallbash.sh" ] && [ -f "$HOME/.cache/hyde/wall.set" ]; then
        "$HOME/.local/share/bin/swwwallbash.sh" "$HOME/.cache/hyde/wall.set" >/dev/null 2>&1 || true
    fi
    command -v kbuildsycoca6 >/dev/null 2>&1 && kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    echo -e "${GREEN}[OK] UI Polish (Rofi, Clipboard, GTK, Dolphin) applied!${NC}"
}

run_gpu_switcher() {
    if [ "$IS_LAPTOP" != "yes" ]; then
        echo -e "\n${YELLOW}[i] Desktop detected — laptop hybrid GPU switcher skipped.${NC}"
        return 0
    fi
    local gpu_cmd="$SCRIPT_DIR/dotfiles/bin/gpu"
    [ -x "$HOME/.local/share/bin/gpu" ] && gpu_cmd="$HOME/.local/share/bin/gpu"
    echo ""
    "$gpu_cmd" status || true
    echo -e "\n${CYAN}${BOLD}Laptop GPU Mode Switcher:${NC}"
    echo -e "  1) Hybrid     (iGPU desktop + dGPU for games & HDMI — recommended)"
    echo -e "  2) Integrated (iGPU only — max battery)"
    echo -e "  3) NVIDIA     (Dedicated GPU + auto-detected DM fix)"
    echo -e "  4) Patch SDDM Xsetup for hybrid AMD+NVIDIA login screen"
    echo -e "  0) Back"
    read -rp "Choose: " gchoice
    case "${gchoice:-0}" in
        1) "$gpu_cmd" hybrid ;;
        2) "$gpu_cmd" integrated ;;
        3) "$gpu_cmd" nvidia ;;
        4)
            if [ -f /usr/share/sddm/scripts/Xsetup ] && ! grep -q "setprovideroutputsource" /usr/share/sddm/scripts/Xsetup; then
                sudo sed -i '2a xrandr --setprovideroutputsource 1 0 2>/dev/null || true\nxrandr --auto 2>/dev/null || true' /usr/share/sddm/scripts/Xsetup
                echo -e "${GREEN}[OK] Patched /usr/share/sddm/scripts/Xsetup for hybrid laptops.${NC}"
            else
                echo -e "${GREEN}[OK] SDDM Xsetup already patched.${NC}"
            fi
            ;;
        *) ;;
    esac
}

run_check_update() {
    bash "$SCRIPT_DIR/check-update.sh" "$@"
}

run_core_pack() {
    run_waybar
    run_dunst
    run_animations
    run_fast_boot
    run_ui_polish
    echo -e "\n${GREEN}${BOLD}[OK] All Core Visual & Speed optimizations applied!${NC}"
}

dispatch_choice() {
    case "$1" in
        1) run_waybar ;;
        2) run_dunst ;;
        3) run_animations ;;
        4) run_fast_boot ;;
        5) run_keyboard_clipboard ;;
        6) run_zen_theme ;;
        7) run_task_manager ;;
        8) run_display_tools ;;
        9) run_fav_preset ;;
        10) run_full_restore ;;
        11) run_ui_polish ;;
        12) run_gpu_switcher ;;
        c|C) run_check_update ;;
        a|A) run_core_pack ;;
        q|Q|0) exit 0 ;;
        *) echo -e "${RED}Invalid option: $1${NC}" ;;
    esac
}

show_menu() {
    clear
    echo -e "${CYAN}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}${BOLD}║        CachyOS + Hyprland All-In-One Setup Center            ║${NC}"
    echo -e "${CYAN}${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
    echo -e "${DIM}  User: $USER  |  Device: $DEVICE_TYPE  |  GPU: $GPU_VENDOR  |  Hyprland: $IS_HYPRLAND${NC}\n"

    echo -e "  ${GREEN}${BOLD}1)${NC}  🎨 Waybar Setup          ${DIM}(Real app icons + sleek workspace pills)${NC}"
    echo -e "  ${GREEN}${BOLD}2)${NC}  🔔 Dunst Notifications   ${DIM}(Borderless frosted glass + Wallbash sync)${NC}"
    echo -e "  ${GREEN}${BOLD}3)${NC}  ✨ Smooth Animations     ${DIM}(Silky workspace slide + crisp transitions)${NC}"
    echo -e "  ${GREEN}${BOLD}4)${NC}  ⚡ Fast Boot & Shutdown  ${DIM}(3s timeouts + dynamic GPU anti-stutter)${NC}"
    echo -e "  ${CYAN}${BOLD}5)${NC}  ⌨️  Arabic KB & Clipboard ${DIM}(US/AR layout + cliphist setup)${NC}"
    echo -e "  ${CYAN}${BOLD}6)${NC}  🌐 Zen Browser Setup     ${DIM}(Charcoal theme + about:config + unsynced windows)${NC}"
    echo -e "  ${CYAN}${BOLD}7)${NC}  ✅ Task Manager          ${DIM}(CLI todo/doing/donetask + GUI)${NC}"
    echo -e "  ${CYAN}${BOLD}8)${NC}  🖥️  Display & Nightlight  ${DIM}(Monitor layout, nightlight, SDDM)${NC}"
    echo -e "  ${MAGENTA}${BOLD}9)${NC}  ⭐ Omar's Favorite Pack  ${DIM}(Waybar + Dunst + Animations + Wallpaper)${NC}"
    echo -e "  ${YELLOW}${BOLD}10)${NC} 🚀 Full System Restore   ${DIM}(Complete fresh-machine restore_my_setup.sh)${NC}"
    echo -e "  ${GREEN}${BOLD}11)${NC} 🪟 UI Glass & Dolphin    ${DIM}(Rofi glass + Super+V thumbs + GTK/Dolphin)${NC}"
    if [ "$IS_LAPTOP" = "yes" ]; then
        echo -e "  ${MAGENTA}${BOLD}12)${NC} 🎮 Laptop GPU Switcher   ${DIM}(Hybrid / Integrated / NVIDIA + SDDM fix)${NC}"
    fi
    echo ""
    echo -e "  ${CYAN}${BOLD}c)${NC}  🔄 Check & Update      ${DIM}(Skip installed/synced items, install/update missing only)${NC}"
    echo -e "  ${GREEN}${BOLD}a)${NC}  🔥 Apply Core Pack       ${DIM}(Runs 1 + 2 + 3 + 4 + 11 automatically)${NC}"
    echo -e "  ${RED}${BOLD}q)${NC}  ❌ Quit"
    echo ""
    echo -e "${DIM}  Tip: You can pick multiple options separated by spaces (e.g. 1 2 3)${NC}"
}

detect_env

# Direct CLI mode (non-interactive)
if [ $# -gt 0 ]; then
    case "$1" in
        --check|--update)
            shift
            run_check_update "$@"
            exit 0
            ;;
        --check-only|--dry-run)
            shift
            run_check_update --dry-run "$@"
            exit 0
            ;;
    esac
    for arg in "$@"; do
        case "$arg" in
            --waybar)     run_waybar ;;
            --dunst)      run_dunst ;;
            --animations) run_animations ;;
            --fast-boot)  run_fast_boot ;;
            --zen)        run_zen_theme ;;
            --ui-polish)  run_ui_polish ;;
            --fav)        run_fav_preset ;;
            --all|--core) run_core_pack ;;
            --restore)    run_full_restore ;;
            --check|--update) run_check_update ;;
            --check-only|--dry-run) run_check_update --dry-run ;;
            -h|--help)
                echo "Usage: ./setup.sh [--check|--update] [--check-only|--dry-run] [--waybar] [--dunst] [--animations] [--fast-boot] [--zen] [--ui-polish] [--fav] [--all] [--restore]"
                exit 0
                ;;
            *)
                echo -e "${RED}Unknown flag: $arg${NC}"
                exit 1
                ;;
        esac
    done
    exit 0
fi

# Interactive Menu Loop
while true; do
    show_menu
    read -rp "Select option(s): " choices
    [ -z "${choices:-}" ] && continue
    for c in $choices; do
        dispatch_choice "$c"
    done
    echo ""
    read -rp "Press Enter to return to menu..." _
done
