#!/usr/bin/env bash
set -euo pipefail

#===============================================================================
#   CachyOS + Hyprland Smart Check & Full Incremental Updater (check-update.sh)
#   Checks EVERY component added to the repo/system:
#     1. Packages (dynamically read from restore_my_setup.sh + GPU drivers)
#     2. All Dotfiles, Hyprland (incl. nvidia.conf), Waybar, Dunst, Rofi, GTK,
#        Dolphin, Kvantum, Swappy, VS Code settings, Antigravity flags, Scripts
#     3. Desktop App Launchers (Monitor Layout, Display Settings, Night Light)
#     4. VS Code Extensions (dynamically read from restore_my_setup.sh)
#     5. Zen Browser Charcoal Theme (all profiles)
#     6. YapFast Onyx Glass Theme (exact SHA-256 verification)
#     7. Task Manager Shell Hooks (Fish/Zsh) & Custom Wallpaper
#     8. Fast Boot/Shutdown, GPU Anti-Stutter, udev rules, Hybrid Laptop SDDM
#     9. Custom Arabic Keyboard Layout (thal_bksl)
#    10. Core Systemd Services
#
#   SKIPS everything already installed & matching (zero wasted work/sudo).
#   INSTALLS / UPDATES ONLY what is missing or newly added/changed in the repo.
#   NEVER overwrites machine-specific files like monitors.conf.
#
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

DRY_RUN=false
AUTO_YES=false
DO_PULL=true
CHECK_PKGS=true
CHECK_SYS=true
CHECK_VSCODE=true
VERBOSE=false

for arg in "$@"; do
    case "$arg" in
        --dry-run|--check-only|-n) DRY_RUN=true ;;
        -y|--yes)                  AUTO_YES=true ;;
        --no-pull)                 DO_PULL=false ;;
        --no-pkgs|--skip-pkgs)     CHECK_PKGS=false ;;
        --no-sys|--skip-sys)       CHECK_SYS=false ;;
        --no-vscode|--skip-vscode) CHECK_VSCODE=false ;;
        -v|--verbose)              VERBOSE=true ;;
        -h|--help)
            cat << 'HELP'
Usage: ./check-update.sh [OPTIONS]

Smart Check & Full Incremental Updater for CachyOS + Hyprland dotfiles.
Pulls latest repo updates, skips everything already installed/synced,
and installs/updates ONLY what is missing or newly added to the system config.

Options:
  --dry-run, --check-only, -n   Check & report only (make no changes)
  -y, --yes                     Apply all missing/outdated items without prompting
  --no-pull                     Skip automatic git pull from origin
  --no-pkgs, --skip-pkgs        Skip checking/installing pacman/AUR packages
  --no-sys, --skip-sys          Skip checking system tweaks (fast-boot, services, XKB, SDDM)
  --no-vscode, --skip-vscode    Skip syncing VS Code settings.json & extensions
  -v, --verbose                 Show every skipped file individually
  -h, --help                    Show this help message
HELP
            exit 0
            ;;
        *)
            echo -e "${RED}[ERROR] Unknown option: $arg (use --help)${NC}"
            exit 1
            ;;
    esac
done

if [ "$EUID" -eq 0 ]; then
    echo -e "${RED}[ERROR] Please do NOT run as root. Run as your normal user (sudo will be used only if needed).${NC}"
    exit 1
fi

#-------------------------------------------------------------------------------
# 0. Auto Git Pull (re-execs itself if newer commits were pulled!)
#-------------------------------------------------------------------------------
if [ "$DO_PULL" = true ] && [ -d "$SCRIPT_DIR/.git" ] && command -v git >/dev/null 2>&1; then
    if [ -z "$(git -C "$SCRIPT_DIR" status --porcelain 2>/dev/null || true)" ]; then
        OLD_HEAD="$(git -C "$SCRIPT_DIR" rev-parse HEAD 2>/dev/null || true)"
        echo -e "${CYAN}[*] Checking GitHub for newer repo updates...${NC}"
        if GIT_TERMINAL_PROMPT=0 git -C "$SCRIPT_DIR" pull --ff-only --quiet 2>/dev/null; then
            NEW_HEAD="$(git -C "$SCRIPT_DIR" rev-parse HEAD 2>/dev/null || true)"
            if [ -n "$OLD_HEAD" ] && [ -n "$NEW_HEAD" ] && [ "$OLD_HEAD" != "$NEW_HEAD" ]; then
                echo -e "${GREEN}[+] Pulled new updates from GitHub:${NC}"
                git -C "$SCRIPT_DIR" log --oneline "${OLD_HEAD}..${NEW_HEAD}" | sed 's/^/    /'
                exec "$0" --no-pull "$@"
            else
                echo -e "${GREEN}[OK] Repo is already on latest commit (${OLD_HEAD:0:7}).${NC}"
            fi
        else
            echo -e "${YELLOW}[i] Could not pull from origin (offline or diverged) — checking against local repo.${NC}"
        fi
    else
        echo -e "${YELLOW}[i] Local uncommitted repo changes detected — skipping git pull.${NC}"
    fi
fi

#-------------------------------------------------------------------------------
# 1. Hardware & Environment Detection
#-------------------------------------------------------------------------------
GPU_VENDOR="Unknown"
HAS_NVIDIA=false
HAS_IGPU=false
if command -v lspci >/dev/null 2>&1; then
    lspci | grep -qiE "(VGA|3D|Display).*NVIDIA" && HAS_NVIDIA=true
    lspci | grep -qiE "(VGA|3D|Display).*(AMD|ATI|Intel)" && HAS_IGPU=true
    if [ "$HAS_NVIDIA" = true ]; then
        GPU_VENDOR="NVIDIA"
    elif lspci | grep -qiE "(VGA|3D|Display).*(AMD|ATI)"; then
        GPU_VENDOR="AMD"
    elif lspci | grep -qiE "(VGA|3D|Display).*Intel"; then
        GPU_VENDOR="Intel"
    fi
fi

IS_LAPTOP=false
DEVICE_TYPE="Desktop"
if ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
    IS_LAPTOP=true
    DEVICE_TYPE="Laptop"
fi

IS_HYBRID_LAPTOP=false
if [ "$IS_LAPTOP" = true ] && [ "$HAS_NVIDIA" = true ] && [ "$HAS_IGPU" = true ]; then
    IS_HYBRID_LAPTOP=true
fi

IS_HYPRLAND=false
[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && IS_HYPRLAND=true

AUR_HELPER=""
if command -v yay >/dev/null 2>&1; then
    AUR_HELPER="yay"
elif command -v paru >/dev/null 2>&1; then
    AUR_HELPER="paru"
fi

echo -e "\n${CYAN}${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}${BOLD}║        CachyOS + Hyprland Smart Check & Update               ║${NC}"
echo -e "${CYAN}${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
echo -e "${DIM}  User: $USER | Device: $DEVICE_TYPE | GPU: $GPU_VENDOR | Hyprland: $IS_HYPRLAND | Dry-Run: $DRY_RUN${NC}\n"

# Counters & Action Queues
SKIP_COUNT=0
MISSING_PKGS=()
MISSING_VSCODE_EXTS=()
FILE_SYNC_SRC=()
FILE_SYNC_DST=()
FILE_SYNC_TAG=()     # hypr | waybar | dunst | ui | bin | vscode | swappy | task | wallpaper
FILE_SYNC_MODE=()    # copy | waybar_cfg | hypr_userprefs | swappy_cfg | chmod_x
FILE_SYNC_STATUS=()  # MISSING | OUTDATED
MISSING_DESKTOPS=()

NEED_ZEN_THEME=false
NEED_YAPFAST_THEME=false
NEED_TASK_HOOKS=false
NEED_FAST_BOOT=false
NEED_HYBRID_SDDM=false
NEED_ARABIC_KB=false
NEED_SERVICES=()
NEED_ANTIGRAVITY_FLAGS=false
NEED_DUNSTRC=false
NEED_8188EU_REBUILD=false

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

#-------------------------------------------------------------------------------
# Helpers: Smart normalized comparison & sync
#-------------------------------------------------------------------------------
render_expected() {
    local src="$1" mode="$2" dst="$3" out="$4"
    case "$mode" in
        waybar_cfg)
            sed "s|/home/omar|$HOME|g; s|\\\$HOME|$HOME|g" "$src" > "$out"
            if [ "$IS_LAPTOP" = false ]; then
                sed -i 's/"battery","custom\/separator",//g' "$out"
            fi
            ;;
        hypr_userprefs)
            cp -f "$src" "$out"
            if [ -f "$dst" ]; then
                local cur_line
                cur_line="$(grep -m1 '# initial_cursor_screen' "$dst" || true)"
                if [ -n "$cur_line" ] && ! grep -q '# initial_cursor_screen' "$out"; then
                    printf '%s\n' "$cur_line" >> "$out"
                fi
            fi
            ;;
        swappy_cfg)
            sed "s|/home/omar|$HOME|g; s|\\\$HOME|$HOME|g" "$src" > "$out"
            ;;
        vscode_cfg)
            sed "s|/home/omar|$HOME|g; s|\\\$HOME|$HOME|g" "$src" > "$out"
            # Dynamically resolve installed vscode-animations version (avoid broken path on any user/version)
            local anim_js=""
            for ext_root in "$HOME/.vscode-oss/extensions" "$HOME/.vscode/extensions"; do
                if [ -d "$ext_root" ]; then
                    anim_js="$(find "$ext_root" -maxdepth 3 -path "*brandonkirbyson.vscode-animations*/dist/updateHandler.js" 2>/dev/null | head -n1 || true)"
                    [ -n "$anim_js" ] && break
                fi
            done
            if [ -n "$anim_js" ]; then
                sed -i "s|file://[^\"]*brandonkirbyson\\.vscode-animations[^\"]*updateHandler\\.js|file://${anim_js}|g" "$out"
            fi
            ;;
        *)
            cp -f "$src" "$out"
            ;;
    esac
}

normalize_for_cmp() {
    local file="$1" mode="$2" out="$3"
    case "$mode" in
        hypr_userprefs)
            grep -v '# initial_cursor_screen' "$file" | sed -e '$a\' > "$out"
            ;;
        swappy_cfg)
            grep -v '^save_filename_format=' "$file" | sed -e '$a\' > "$out"
            ;;
        *)
            sed -e '$a\' "$file" > "$out"
            ;;
    esac
}

check_file_sync() {
    local src="$1" dst="$2" tag="$3" mode="${4:-copy}"
    [ -f "$src" ] || return 0
    local key
    key="$(echo "$dst" | tr '/ ' '__')"
    local expected="$TMP_DIR/expected_${key}"
    local norm_exp="$TMP_DIR/norm_exp_${key}"
    local norm_dst="$TMP_DIR/norm_dst_${key}"
    render_expected "$src" "$mode" "$dst" "$expected"
    if [ ! -f "$dst" ]; then
        FILE_SYNC_SRC+=("$src")
        FILE_SYNC_DST+=("$dst")
        FILE_SYNC_TAG+=("$tag")
        FILE_SYNC_MODE+=("$mode")
        FILE_SYNC_STATUS+=("MISSING")
    else
        normalize_for_cmp "$expected" "$mode" "$norm_exp"
        normalize_for_cmp "$dst" "$mode" "$norm_dst"
        if ! cmp -s "$norm_exp" "$norm_dst"; then
            FILE_SYNC_SRC+=("$src")
            FILE_SYNC_DST+=("$dst")
            FILE_SYNC_TAG+=("$tag")
            FILE_SYNC_MODE+=("$mode")
            FILE_SYNC_STATUS+=("OUTDATED")
        else
            SKIP_COUNT=$((SKIP_COUNT + 1))
            if [ "$VERBOSE" = true ]; then
                echo -e "  ${GREEN}[SKIP]${NC} ${dst/#$HOME/\~}"
            fi
        fi
    fi
}

#-------------------------------------------------------------------------------
# [1/10] Packages (dynamically read from restore_my_setup.sh + GPU drivers)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[1/10] Checking packages...${NC}"
if [ "$CHECK_PKGS" = true ]; then
    declare -A INSTALLED_PKGS=()
    while IFS= read -r p; do
        [ -n "$p" ] && INSTALLED_PKGS["$p"]=1
    done < <(pacman -Qq 2>/dev/null || true)

    pkg_installed_any() {
        local candidate
        for candidate in "$@"; do
            [ -n "${INSTALLED_PKGS[$candidate]:-}" ] && return 0
        done
        return 1
    }

    CORE_PKGS=()
    if [ -f "$SCRIPT_DIR/restore_my_setup.sh" ]; then
        while IFS= read -r tok; do
            [ -z "$tok" ] && continue
            [ "$tok" = "8188eu-dkms-git" ] && continue  # hardware-specific, checked via lsusb below
            CORE_PKGS+=("$tok")
        done < <(sed -n '/^REQUIRED_PACKAGES=(/,/^)/p' "$SCRIPT_DIR/restore_my_setup.sh" | grep -vE '^(REQUIRED_PACKAGES=\(|\)|[[:space:]]*#)' | tr -s '[:space:]' '\n')
    fi

    if [ ${#CORE_PKGS[@]} -eq 0 ]; then
        CORE_PKGS=(
            hyprland waybar dunst rofi kitty firefox zen-browser-bin yapfast-bin claude-desktop code
            dolphin ark yazi 7zip resvg zoxide sddm-astronaut-theme trash-cli libreoffice-fresh btop
            nwg-displays swaylock-effects-git wlogout cliphist hyprpicker hyprsunset hyprlock
            grimblast-git slurp swappy jq polkit-kde-agent eza awesome-terminal-fonts
            ttf-meslo-nerd ttf-jetbrains-mono-nerd maplemono-nf blueman bluez bluez-utils
            network-manager-applet brightnessctl pamixer playerctl udiskie nwg-look kvantum
            kvantum-qt5 qt5ct qt6ct qt5-wayland qt6-wayland qt6-5compat qt6-virtualkeyboard
            qt6-multimedia awww parallel pacman-contrib imagemagick ffmpegthumbs kde-cli-tools
            xdg-utils vim bc antigravity antigravity-cli prismlauncher cava tk python-gobject
            libadwaita wtype gnome-keyring ttf-cascadia-code-nerd python-pywal oh-my-zsh-git
            zsh-theme-powerlevel10k zsh-autosuggestions zsh-syntax-highlighting zsh-completions
            wl-clipboard qt5-graphicaleffects qt5-quickcontrols qt5-quickcontrols2 seahorse
            networkmanager zenity fastfetch fzf cachyos-fish-config psmisc python dnsmasq hostapd
            iw sddm ananicy-cpp gammastep
        )
    fi

    if command -v lsusb >/dev/null 2>&1 && lsusb | grep -qiE "0bda:(8179|0179)|2357:010c"; then
        CORE_PKGS+=(8188eu-dkms-git)
    fi

    if [ "$GPU_VENDOR" = "NVIDIA" ]; then
        CORE_PKGS+=(nvidia-utils lib32-nvidia-utils nvidia-settings)
        if [ "$IS_HYBRID_LAPTOP" = true ]; then
            lspci 2>/dev/null | grep -qiE "(VGA|3D|Display).*(AMD|ATI)" && CORE_PKGS+=(mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon)
            lspci 2>/dev/null | grep -qiE "(VGA|3D|Display).*Intel" && CORE_PKGS+=(mesa lib32-mesa vulkan-intel lib32-vulkan-intel)
        fi
    elif [ "$GPU_VENDOR" = "AMD" ]; then
        CORE_PKGS+=(mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon)
    elif [ "$GPU_VENDOR" = "Intel" ]; then
        CORE_PKGS+=(mesa lib32-mesa vulkan-intel lib32-vulkan-intel)
    fi

    PKG_OK=0
    for pkg in "${CORE_PKGS[@]}"; do
        case "$pkg" in
            hyprland)              pkg_installed_any hyprland hyprland-git && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            code)                  pkg_installed_any code visual-studio-code-bin vscodium-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            firefox)               pkg_installed_any firefox firefox-developer-edition zen-browser-bin zen-browser zen-browser-avx2-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            zen-browser-bin)       pkg_installed_any zen-browser-bin zen-browser zen-browser-avx2-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            yapfast-bin)           pkg_installed_any yapfast-bin yapfast yapfast-git yapfast-nightly-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            claude-desktop)        pkg_installed_any claude-desktop claude-desktop-bin claude-desktop-native && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            awww)                  pkg_installed_any awww awww-git swww swww-git && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            rofi)                  pkg_installed_any rofi rofi-wayland && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            grimblast-git)         pkg_installed_any grimblast-git grimblast && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            swaylock-effects-git)  pkg_installed_any swaylock-effects-git swaylock-effects && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            antigravity)           pkg_installed_any antigravity antigravity-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            nvidia-utils)          pkg_installed_any nvidia-utils nvidia-open-dkms nvidia-dkms && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            *)                     pkg_installed_any "$pkg" && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
        esac
    done

    SKIP_COUNT=$((SKIP_COUNT + PKG_OK))
    if [ ${#MISSING_PKGS[@]} -eq 0 ]; then
        echo -e "  ${GREEN}[SKIP]${NC} All ${PKG_OK}/${#CORE_PKGS[@]} required packages are already installed."
    else
        echo -e "  ${GREEN}[SKIP]${NC} ${PKG_OK}/${#CORE_PKGS[@]} packages already installed."
        echo -e "  ${YELLOW}[MISSING]${NC} ${#MISSING_PKGS[@]} package(s): ${MISSING_PKGS[*]}"
    fi
else
    echo -e "  ${DIM}[SKIP] Package check disabled (--no-pkgs).${NC}"
fi

#-------------------------------------------------------------------------------
# [2/10] Dotfiles & Helper Scripts (dynamically scans bin/, modules/, animations/)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[2/10] Checking Hyprland, Waybar, UI, VS Code & helper scripts...${NC}"

# Hyprland (NEVER overwrites monitors.conf if it already exists!)
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/windowrules.conf" "$HOME/.config/hypr/windowrules.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/userprefs.conf" "$HOME/.config/hypr/userprefs.conf" hypr hypr_userprefs
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/themes/theme.conf" "$HOME/.config/hypr/themes/theme.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/animations.conf" "$HOME/.config/hypr/animations.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/keybindings.conf" "$HOME/.config/hypr/keybindings.conf" hypr copy
if [ "$HAS_NVIDIA" = true ] && [ "$IS_HYBRID_LAPTOP" = false ] && [ -f "$SCRIPT_DIR/dotfiles/hypr/nvidia.conf" ]; then
    check_file_sync "$SCRIPT_DIR/dotfiles/hypr/nvidia.conf" "$HOME/.config/hypr/nvidia.conf" hypr copy
fi
if [ -d "$SCRIPT_DIR/dotfiles/hypr/animations" ]; then
    for af in "$SCRIPT_DIR/dotfiles/hypr/animations/"*.conf; do
        [ -f "$af" ] || continue
        check_file_sync "$af" "$HOME/.config/hypr/animations/$(basename "$af")" hypr copy
    done
fi
if [ ! -f "$HOME/.config/hypr/monitors.conf" ] && [ -f "$SCRIPT_DIR/dotfiles/hypr/monitors.conf" ]; then
    check_file_sync "$SCRIPT_DIR/dotfiles/hypr/monitors.conf" "$HOME/.config/hypr/monitors.conf" hypr copy
else
    SKIP_COUNT=$((SKIP_COUNT + 1))
    [ "$VERBOSE" = true ] && echo -e "  ${GREEN}[SKIP]${NC} ~/.config/hypr/monitors.conf (machine-specific, preserved)"
fi

# Waybar (dynamic modules scan)
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/config.jsonc" "$HOME/.config/waybar/config.jsonc" waybar waybar_cfg
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/style.css" "$HOME/.config/waybar/style.css" waybar copy
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/style.css" "$HOME/.config/waybar/modules/style.css" waybar copy
if [ -d "$SCRIPT_DIR/dotfiles/waybar/modules" ]; then
    for mf in "$SCRIPT_DIR/dotfiles/waybar/modules/"*.jsonc; do
        [ -f "$mf" ] || continue
        check_file_sync "$mf" "$HOME/.config/waybar/modules/$(basename "$mf")" waybar copy
    done
fi
check_file_sync "$SCRIPT_DIR/prayer_times.py" "$HOME/.local/share/bin/prayer_times.py" waybar chmod_x

# Helper scripts & GUI tools (dynamic dotfiles/bin/ scan)
if [ -d "$SCRIPT_DIR/dotfiles/bin" ]; then
    for f in "$SCRIPT_DIR/dotfiles/bin/"*; do
        [ -f "$f" ] || continue
        check_file_sync "$f" "$HOME/.local/share/bin/$(basename "$f")" bin chmod_x
    done
fi
for tool in monitor-layout-gui.py hypr-display-settings.py nightlight-gui.py sddm-screen-config.py setup-zen-browser-theme.sh screenshot.sh; do
    [ -f "$SCRIPT_DIR/$tool" ] && check_file_sync "$SCRIPT_DIR/$tool" "$HOME/.local/share/bin/$tool" bin chmod_x
done
[ -f "$SCRIPT_DIR/double-pageup.sh" ] && check_file_sync "$SCRIPT_DIR/double-pageup.sh" "$HOME/.local/bin/double-pageup.sh" bin chmod_x

# Task Manager executables
for ttool in doing donetask todo rmtask edittask manage_tasks.py task-manager-gui.py; do
    [ -f "$SCRIPT_DIR/$ttool" ] && check_file_sync "$SCRIPT_DIR/$ttool" "$HOME/.local/share/bin/$ttool" task chmod_x
done

# Rofi, GTK3/GTK4, Dolphin, Kvantum, Swappy, Dunst
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/styles/style_5.rasi" "$HOME/.config/rofi/styles/style_5.rasi" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/clipboard.rasi" "$HOME/.config/rofi/clipboard.rasi" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/rofi.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/rofi.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/gtk/gtk3.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk3.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/gtk/gtk4.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk4.dcol" ui copy
[ -f "$SCRIPT_DIR/dotfiles/gtk/gtk4-user.css" ] && check_file_sync "$SCRIPT_DIR/dotfiles/gtk/gtk4-user.css" "$HOME/.config/gtk-4.0/gtk.css" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/dolphinrc" "$HOME/.config/dolphinrc" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/qt6ct.conf" "$HOME/.config/qt6ct/qt6ct.conf" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/kvconfig.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvconfig.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/kvantum.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvantum.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/swappy/config" "$HOME/.config/swappy/config" swappy swappy_cfg
check_file_sync "$SCRIPT_DIR/dotfiles/dunst/dunst.conf" "$HOME/.config/dunst/dunst.conf" dunst copy
check_file_sync "$SCRIPT_DIR/dotfiles/dunst/dunst.dcol" "$HOME/.config/hyde/wallbash/Wall-Ways/notification/dunst.dcol" dunst copy
if [ ! -f "$HOME/.config/dunst/dunstrc" ]; then
    NEED_DUNSTRC=true
fi

# Custom fonts (e.g., DynaPuff for VS Code)
if [ -d "$SCRIPT_DIR/dotfiles/fonts" ]; then
    for ff in "$SCRIPT_DIR/dotfiles/fonts/"*.ttf "$SCRIPT_DIR/dotfiles/fonts/"*.otf; do
        [ -f "$ff" ] || continue
        check_file_sync "$ff" "$HOME/.local/share/fonts/$(basename "$ff")" font copy
    done
fi

# VS Code settings & keybindings
if [ "$CHECK_VSCODE" = true ]; then
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code - OSS/User/settings.json" "$HOME/.config/Code - OSS/User/settings.json" vscode vscode_cfg
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code/User/settings.json" "$HOME/.config/Code/User/settings.json" vscode vscode_cfg
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code - OSS/User/keybindings.json" "$HOME/.config/Code - OSS/User/keybindings.json" vscode copy
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code/User/keybindings.json" "$HOME/.config/Code/User/keybindings.json" vscode copy
fi

# Antigravity keyring flags
if [ ! -f "$HOME/.config/antigravity-flags.conf" ] || ! grep -q "gnome-libsecret" "$HOME/.config/antigravity-flags.conf" 2>/dev/null \
   || [ ! -f "$HOME/.config/antigravity-ide-flags.conf" ] || ! grep -q "gnome-libsecret" "$HOME/.config/antigravity-ide-flags.conf" 2>/dev/null; then
    NEED_ANTIGRAVITY_FLAGS=true
else
    SKIP_COUNT=$((SKIP_COUNT + 1))
fi

if [ ${#FILE_SYNC_DST[@]} -eq 0 ] && [ "$NEED_ANTIGRAVITY_FLAGS" = false ] && [ "$NEED_DUNSTRC" = false ]; then
    echo -e "  ${GREEN}[SKIP]${NC} All dotfiles & scripts match the repo."
else
    for i in "${!FILE_SYNC_DST[@]}"; do
        st="${FILE_SYNC_STATUS[$i]}"
        col="$YELLOW"
        [ "$st" = "MISSING" ] && col="$MAGENTA"
        echo -e "  ${col}[${st}]${NC} (${FILE_SYNC_TAG[$i]}) ${FILE_SYNC_DST[$i]/#$HOME/\~}"
    done
    [ "$NEED_ANTIGRAVITY_FLAGS" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} ~/.config/antigravity{,-ide}-flags.conf"
    [ "$NEED_DUNSTRC" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} ~/.config/dunst/dunstrc"
fi

#-------------------------------------------------------------------------------
# [3/10] Desktop App Launchers (.desktop entries)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[3/10] Checking Desktop app launchers...${NC}"
DESKTOP_NAMES=(monitor-layout-gui hypr-display-settings nightlight-gui)
for dname in "${DESKTOP_NAMES[@]}"; do
    dfile="$HOME/.local/share/applications/${dname}.desktop"
    if [ ! -f "$dfile" ] || ! grep -q "$HOME/.local/share/bin/${dname}.py" "$dfile" 2>/dev/null; then
        MISSING_DESKTOPS+=("$dname")
    else
        SKIP_COUNT=$((SKIP_COUNT + 1))
    fi
done
if [ ${#MISSING_DESKTOPS[@]} -eq 0 ]; then
    echo -e "  ${GREEN}[SKIP]${NC} All GUI desktop launchers are installed."
else
    echo -e "  ${MAGENTA}[MISSING]${NC} Desktop launchers: ${MISSING_DESKTOPS[*]}"
fi

#-------------------------------------------------------------------------------
# [4/10] VS Code Extensions (dynamically parsed from restore_my_setup.sh)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[4/10] Checking VS Code extensions...${NC}"
if [ "$CHECK_VSCODE" = true ] && command -v code >/dev/null 2>&1; then
    declare -A INSTALLED_EXTS=()
    while IFS= read -r e; do
        e="${e,,}"
        [ -n "$e" ] && INSTALLED_EXTS["$e"]=1
    done < <(code --list-extensions 2>/dev/null || true)

    REPO_EXTS=()
    if [ -f "$SCRIPT_DIR/restore_my_setup.sh" ]; then
        while IFS= read -r ext; do
            [ -n "$ext" ] && REPO_EXTS+=("$ext")
        done < <(sed -n '/VSCODE_EXTS=(/,/^[[:space:]]*)/p' "$SCRIPT_DIR/restore_my_setup.sh" | grep -vE 'VSCODE_EXTS=\(|\)' | tr -s '[:space:]' '\n')
    fi

    EXT_OK=0
    for ext in "${REPO_EXTS[@]}"; do
        if [ -n "${INSTALLED_EXTS[${ext,,}]:-}" ]; then
            EXT_OK=$((EXT_OK + 1))
        else
            MISSING_VSCODE_EXTS+=("$ext")
        fi
    done
    SKIP_COUNT=$((SKIP_COUNT + EXT_OK))
    if [ ${#MISSING_VSCODE_EXTS[@]} -eq 0 ]; then
        echo -e "  ${GREEN}[SKIP]${NC} All ${EXT_OK}/${#REPO_EXTS[@]} VS Code extensions are already installed."
    else
        echo -e "  ${GREEN}[SKIP]${NC} ${EXT_OK}/${#REPO_EXTS[@]} extensions already installed."
        echo -e "  ${YELLOW}[MISSING]${NC} ${#MISSING_VSCODE_EXTS[@]} extension(s): ${MISSING_VSCODE_EXTS[*]}"
    fi
else
    echo -e "  ${DIM}[SKIP] VS Code extension check skipped.${NC}"
fi

#-------------------------------------------------------------------------------
# [5/10] Zen Browser Charcoal Theme
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[5/10] Checking Zen Browser Charcoal theme...${NC}"
ZEN_PROFILES=()
for base in "$HOME/.config/zen" "$HOME/.zen"; do
    [ -d "$base" ] || continue
    while IFS= read -r -d '' dir; do
        bname="$(basename "$dir")"
        case "$bname" in
            "Profile Groups"|"firefox-mpris"|"Crash Reports"|"Pending Pings") continue ;;
        esac
        if [ -f "$dir/prefs.js" ] || [[ "$bname" == *Default* ]] || [[ "$bname" == *release* ]]; then
            ZEN_PROFILES+=("$dir")
        fi
    done < <(find "$base" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null)
done

if [ ${#ZEN_PROFILES[@]} -eq 0 ]; then
    if command -v zen-browser >/dev/null 2>&1 || [ -x /opt/zen-browser-bin/zen-bin ] || printf '%s\n' "${MISSING_PKGS[@]:-}" | grep -qx "zen-browser-bin"; then
        NEED_ZEN_THEME=true
        echo -e "  ${MAGENTA}[MISSING]${NC} Zen Browser profile theme not pre-seeded yet."
    else
        echo -e "  ${DIM}[SKIP] Zen Browser not installed.${NC}"
    fi
else
    for zp in "${ZEN_PROFILES[@]}"; do
        if [ ! -f "$zp/chrome/userChrome.css" ] \
           || ! grep -q "zen-compact-mode-toolbar-background" "$zp/chrome/userChrome.css" 2>/dev/null \
           || ! grep -q "\.zen-browser-generic-background::after" "$zp/chrome/userChrome.css" 2>/dev/null \
           || ! grep -q "#426B3A" "$zp/chrome/userChrome.css" 2>/dev/null \
           || [ ! -f "$zp/user.js" ] \
           || ! grep -q '"zen.view.use-single-toolbar", false' "$zp/user.js" 2>/dev/null \
           || ! grep -q '"zen.theme.acrylic-sidebar", false' "$zp/user.js" 2>/dev/null \
           || ([ -f "$zp/chrome/zen-themes.css" ] && grep -qE "Hide Toolbar|mod\.devdinc\.hide-navbar" "$zp/chrome/zen-themes.css" 2>/dev/null) \
           || [ ! -f "$zp/customKeys.json" ]; then
            NEED_ZEN_THEME=true
            echo -e "  ${YELLOW}[OUTDATED]${NC} Zen profile: $(basename "$zp")"
        fi
    done
    if [ "$NEED_ZEN_THEME" = false ]; then
        SKIP_COUNT=$((SKIP_COUNT + ${#ZEN_PROFILES[@]}))
        echo -e "  ${GREEN}[SKIP]${NC} Zen Browser theme is up to date across ${#ZEN_PROFILES[@]} profile(s)."
    fi
fi

#-------------------------------------------------------------------------------
# [6/10] YapFast Onyx Glass Theme
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[6/10] Checking YapFast Onyx Glass theme...${NC}"
YAP_SRC="$SCRIPT_DIR/dotfiles/yapfast/onyx-glass/theme.json"
YAP_LOCK="$HOME/.local/share/yapfast/themes/lock.json"
if [ -f "$YAP_SRC" ]; then
    if command -v yapfast >/dev/null 2>&1 || printf '%s\n' "${MISSING_PKGS[@]:-}" | grep -qx "yapfast-bin"; then
        YAP_EXPECTED_SHA="$(command -v sha256sum >/dev/null 2>&1 && sha256sum "$YAP_SRC" | awk '{print $1}' || true)"
        if [ -f "$YAP_LOCK" ] && grep -q "\"$YAP_EXPECTED_SHA\"" "$YAP_LOCK" 2>/dev/null; then
            SKIP_COUNT=$((SKIP_COUNT + 1))
            echo -e "  ${GREEN}[SKIP]${NC} YapFast Onyx Glass theme matches repo (${YAP_EXPECTED_SHA:0:10})."
        else
            NEED_YAPFAST_THEME=true
            echo -e "  ${YELLOW}[OUTDATED/MISSING]${NC} YapFast Onyx Glass theme needs install/update."
        fi
    else
        echo -e "  ${DIM}[SKIP] YapFast not installed.${NC}"
    fi
fi

#-------------------------------------------------------------------------------
# [7/10] Task Manager Shell Integration & Custom Wallpaper
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[7/10] Checking Task Manager shell hooks & custom wallpaper...${NC}"
if [ ! -f "$HOME/.config/fastfetch/tasks.txt" ]; then
    NEED_TASK_HOOKS=true
elif [ -f "$HOME/.config/fish/config.fish" ] && ! grep -q "functions -e todo doing" "$HOME/.config/fish/config.fish" 2>/dev/null; then
    NEED_TASK_HOOKS=true
else
    SKIP_COUNT=$((SKIP_COUNT + 1))
fi

WALL_SRC=""
[ -f "$SCRIPT_DIR/wallpapers/background_for_me.jpg" ] && WALL_SRC="$SCRIPT_DIR/wallpapers/background_for_me.jpg"
[ -z "$WALL_SRC" ] && [ -f "$SCRIPT_DIR/background-for-me.jpg" ] && WALL_SRC="$SCRIPT_DIR/background-for-me.jpg"
WALL_MISSING=false
if [ -n "$WALL_SRC" ]; then
    if [ ! -f "$HOME/.config/hyde/themes/Gruvbox Retro/wallpapers/background_for_me.jpg" ]; then
        WALL_MISSING=true
        FILE_SYNC_SRC+=("$WALL_SRC")
        FILE_SYNC_DST+=("$HOME/.config/hyde/themes/Gruvbox Retro/wallpapers/background_for_me.jpg")
        FILE_SYNC_TAG+=(wallpaper)
        FILE_SYNC_MODE+=(copy)
        FILE_SYNC_STATUS+=(MISSING)
    else
        SKIP_COUNT=$((SKIP_COUNT + 1))
    fi
fi

if [ "$NEED_TASK_HOOKS" = false ] && [ "$WALL_MISSING" = false ]; then
    echo -e "  ${GREEN}[SKIP]${NC} Task Manager shell hooks & custom wallpaper are already in place."
else
    [ "$NEED_TASK_HOOKS" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} Task Manager shell integration / tasks.txt"
    [ "$WALL_MISSING" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} Custom wallpaper background_for_me.jpg"
fi

#-------------------------------------------------------------------------------
# [8/10] Fast Boot / Fast Shutdown, GPU Anti-Stutter, udev & Hybrid SDDM
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[8/10] Checking Fast Boot/Shutdown, GPU anti-stutter & udev rules...${NC}"
if [ "$CHECK_SYS" = true ]; then
    FB_MISSING=()
    [ -f /etc/systemd/system.conf.d/10-fast-shutdown.conf ]     || FB_MISSING+=(system-timeout)
    [ -f /etc/systemd/user.conf.d/10-fast-shutdown.conf ]       || FB_MISSING+=(user-timeout)
    [ -f /etc/systemd/user/wayland-wm@.service.d/timeout.conf ] || FB_MISSING+=(hypr-exit-timeout)
    [ -f /etc/udev/rules.d/81-gamesir-no-libinput-spam.rules ]  || FB_MISSING+=(gamesir-udev)
    if [ "$HAS_NVIDIA" = true ]; then
        [ -f /etc/modprobe.d/nvidia.conf ] || FB_MISSING+=(nvidia-modprobe)
        # Only require aggressive PCIe PM / clock floor on desktop NVIDIA (preserve RTD3 battery life on hybrid laptops)
        if [ "$IS_HYBRID_LAPTOP" = false ]; then
            [ -f /etc/udev/rules.d/80-nvidia-pm.rules ] || FB_MISSING+=(nvidia-pm-udev)
            [ -x /usr/local/bin/nvidia-clock-floor.sh ] || FB_MISSING+=(nvidia-clock-floor)
        fi
    fi
    if [ "$IS_HYBRID_LAPTOP" = true ] && [ -f /usr/share/sddm/scripts/Xsetup ]; then
        if ! grep -q "setprovideroutputsource" /usr/share/sddm/scripts/Xsetup 2>/dev/null; then
            NEED_HYBRID_SDDM=true
        else
            SKIP_COUNT=$((SKIP_COUNT + 1))
        fi
    fi

    # Auto-heal 8188eu DKMS module if driver source is present (or dongle attached) but not built for current kernel
    if [ -d /usr/src ] && compgen -G "/usr/src/8188eu-*" >/dev/null 2>&1 && command -v dkms >/dev/null 2>&1; then
        CUR_KREL="$(uname -r)"
        if dkms status 8188eu 2>/dev/null | grep -q "${CUR_KREL}.*installed"; then
            SKIP_COUNT=$((SKIP_COUNT + 1))
        else
            NEED_8188EU_REBUILD=true
            echo -e "  ${YELLOW}[OUTDATED/UNBUILT]${NC} 8188eu DKMS Wi-Fi driver not built for kernel ${CUR_KREL}"
        fi
    fi

    if [ ${#FB_MISSING[@]} -eq 0 ] && [ "$NEED_HYBRID_SDDM" = false ]; then
        SKIP_COUNT=$((SKIP_COUNT + 1))
        echo -e "  ${GREEN}[SKIP]${NC} Fast Boot/Shutdown, udev & ${GPU_VENDOR} anti-stutter already configured."
    else
        [ ${#FB_MISSING[@]} -gt 0 ] && NEED_FAST_BOOT=true && echo -e "  ${MAGENTA}[MISSING]${NC} Fast Boot/GPU/udev items: ${FB_MISSING[*]}"
        [ "$NEED_HYBRID_SDDM" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} Hybrid laptop SDDM Xsetup provider output patch"
    fi
else
    echo -e "  ${DIM}[SKIP] System check disabled (--no-sys).${NC}"
fi

#-------------------------------------------------------------------------------
# [9/10] Arabic Keyboard Layout (thal_bksl)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[9/10] Checking Arabic keyboard layout (thal_bksl)...${NC}"
if [ "$CHECK_SYS" = true ]; then
    if [ -f /usr/share/X11/xkb/symbols/ara ] && grep -q "thal_bksl" /usr/share/X11/xkb/symbols/ara 2>/dev/null; then
        SKIP_COUNT=$((SKIP_COUNT + 1))
        echo -e "  ${GREEN}[SKIP]${NC} Custom Arabic layout (thal_bksl) already installed."
    else
        NEED_ARABIC_KB=true
        echo -e "  ${MAGENTA}[MISSING]${NC} Custom Arabic layout (thal_bksl) not installed."
    fi
else
    echo -e "  ${DIM}[SKIP] System check disabled (--no-sys).${NC}"
fi

#-------------------------------------------------------------------------------
# [10/10] Core Systemd Services
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[10/10] Checking core systemd services...${NC}"
if [ "$CHECK_SYS" = true ]; then
    HAS_OTHER_DM=false
    for other_dm in gdm lightdm ly greetd lxdm; do
        systemctl is-enabled "${other_dm}.service" >/dev/null 2>&1 && HAS_OTHER_DM=true && break
    done
    for svc in NetworkManager bluetooth sddm ananicy-cpp; do
        if [ "$svc" = "sddm" ] && [ "$HAS_OTHER_DM" = true ]; then
            SKIP_COUNT=$((SKIP_COUNT + 1))
            continue
        fi
        if systemctl list-unit-files "${svc}.service" >/dev/null 2>&1; then
            if systemctl is-enabled "${svc}.service" >/dev/null 2>&1; then
                SKIP_COUNT=$((SKIP_COUNT + 1))
            else
                NEED_SERVICES+=("$svc")
            fi
        fi
    done
    if [ ${#NEED_SERVICES[@]} -eq 0 ]; then
        echo -e "  ${GREEN}[SKIP]${NC} All core services (NetworkManager, bluetooth, sddm, ananicy-cpp) are enabled."
    else
        echo -e "  ${YELLOW}[DISABLED]${NC} Services to enable: ${NEED_SERVICES[*]}"
    fi
else
    echo -e "  ${DIM}[SKIP] Service check disabled (--no-sys).${NC}"
fi

#-------------------------------------------------------------------------------
# Summary & Confirmation
#-------------------------------------------------------------------------------
TOTAL_CHANGES=$(( ${#MISSING_PKGS[@]} + ${#FILE_SYNC_DST[@]} + ${#MISSING_DESKTOPS[@]} + ${#MISSING_VSCODE_EXTS[@]} + ${#NEED_SERVICES[@]} ))
[ "$NEED_ZEN_THEME" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_YAPFAST_THEME" = true ]     && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_TASK_HOOKS" = true ]        && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_FAST_BOOT" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_HYBRID_SDDM" = true ]       && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_ARABIC_KB" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_ANTIGRAVITY_FLAGS" = true ] && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_DUNSTRC" = true ]           && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_8188EU_REBUILD" = true ]    && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))

echo -e "\n${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  ${GREEN}${BOLD}Skipped (already OK):${NC} ${SKIP_COUNT}"
echo -e "  ${YELLOW}${BOLD}Pending updates/fixes:${NC} ${TOTAL_CHANGES}"
echo -e "${CYAN}${BOLD}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

if [ "$TOTAL_CHANGES" -eq 0 ]; then
    echo -e "\n${GREEN}${BOLD}[✓] Everything is already installed and up to date! Nothing to change.${NC}"
    exit 0
fi

if [ "$DRY_RUN" = true ]; then
    echo -e "\n${CYAN}[i] Dry-run complete. Re-run without --dry-run to apply the ${TOTAL_CHANGES} pending update(s).${NC}"
    exit 0
fi

if [ "$AUTO_YES" = false ]; then
    echo ""
    read -rp "Apply these ${TOTAL_CHANGES} missing/outdated update(s) now? [Y/n]: " ans
    if [[ "${ans:-Y}" =~ ^[Nn]$ ]]; then
        echo -e "${YELLOW}[i] Cancelled — no changes made.${NC}"
        exit 0
    fi
fi

#-------------------------------------------------------------------------------
# Apply ONLY Missing / Outdated Items
#-------------------------------------------------------------------------------
CHANGED_HYPR=false
CHANGED_WAYBAR=false
CHANGED_DUNST=false
CHANGED_UI=false
CHANGED_FONT=false

# A. Missing packages
if [ ${#MISSING_PKGS[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Installing ${#MISSING_PKGS[@]} missing package(s)...${NC}"
    if [ -n "$AUR_HELPER" ]; then
        if ! "$AUR_HELPER" -S --needed --noconfirm "${MISSING_PKGS[@]}"; then
            echo -e "${YELLOW}[!] Batch install had an issue — retrying missing packages individually...${NC}"
            for p in "${MISSING_PKGS[@]}"; do
                "$AUR_HELPER" -S --needed --noconfirm "$p" || echo -e "${RED}[WARN] Failed to install: $p${NC}"
            done
        fi
    else
        echo -e "${YELLOW}[!] No AUR helper (yay/paru) found — trying pacman for repo packages...${NC}"
        for p in "${MISSING_PKGS[@]}"; do
            sudo pacman -S --needed --noconfirm "$p" 2>/dev/null || echo -e "${YELLOW}[WARN] Skipped AUR package (install yay first): $p${NC}"
        done
    fi
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1 || true
fi

# B. Missing / outdated dotfiles, scripts & wallpaper
if [ ${#FILE_SYNC_DST[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Syncing ${#FILE_SYNC_DST[@]} missing/outdated file(s)...${NC}"
    for i in "${!FILE_SYNC_DST[@]}"; do
        src="${FILE_SYNC_SRC[$i]}"
        dst="${FILE_SYNC_DST[$i]}"
        tag="${FILE_SYNC_TAG[$i]}"
        mode="${FILE_SYNC_MODE[$i]}"
        mkdir -p "$(dirname "$dst")"
        tmp_out="$TMP_DIR/apply_$i"
        render_expected "$src" "$mode" "$dst" "$tmp_out"
        cp -f "$tmp_out" "$dst"
        [ "$mode" = "chmod_x" ] && chmod +x "$dst"
        echo -e "  ${GREEN}[UPDATED]${NC} ${dst/#$HOME/\~}"
        case "$tag" in
            hypr)   CHANGED_HYPR=true ;;
            waybar) CHANGED_WAYBAR=true ;;
            dunst)  CHANGED_DUNST=true ;;
            ui)     CHANGED_UI=true ;;
            font)   CHANGED_FONT=true ;;
        esac
    done
fi

# C. Antigravity flags
if [ "$NEED_ANTIGRAVITY_FLAGS" = true ]; then
    mkdir -p "$HOME/.config"
    echo "--password-store=gnome-libsecret" > "$HOME/.config/antigravity-flags.conf"
    echo "--password-store=gnome-libsecret" > "$HOME/.config/antigravity-ide-flags.conf"
    echo -e "  ${GREEN}[UPDATED]${NC} ~/.config/antigravity{,-ide}-flags.conf"
fi

# D. Desktop launchers
if [ ${#MISSING_DESKTOPS[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Deploying ${#MISSING_DESKTOPS[@]} missing desktop launcher(s)...${NC}"
    mkdir -p "$HOME/.local/share/applications"
    for dname in "${MISSING_DESKTOPS[@]}"; do
        case "$dname" in
            monitor-layout-gui)
                cat << EOF > "$HOME/.local/share/applications/monitor-layout-gui.desktop"
[Desktop Entry]
Name=Monitor Layout & Alignment
Comment=Arrange Left and Right monitors independently above or below Center screen
Exec=python3 $HOME/.local/share/bin/monitor-layout-gui.py
Icon=preferences-desktop-display
Terminal=false
Type=Application
Categories=Settings;HardwareSettings;
EOF
                ;;
            hypr-display-settings)
                cat << EOF > "$HOME/.local/share/applications/hypr-display-settings.desktop"
[Desktop Entry]
Name=Display & Mouse Settings
Comment=Adjust screen resolution, refresh rate, system zoom, and mouse sensitivity
Exec=python3 $HOME/.local/share/bin/hypr-display-settings.py
Icon=video-display
Terminal=false
Type=Application
Categories=Settings;HardwareSettings;
EOF
                ;;
            nightlight-gui)
                cat << EOF > "$HOME/.local/share/applications/nightlight-gui.desktop"
[Desktop Entry]
Name=Night Light
Comment=Adjust display color temperature and brightness (hyprsunset)
Exec=python3 $HOME/.local/share/bin/nightlight-gui.py
Icon=night-light
Terminal=false
Type=Application
Categories=Settings;HardwareSettings;
EOF
                ;;
        esac
        chmod +x "$HOME/.local/share/applications/${dname}.desktop"
        echo -e "  ${GREEN}[UPDATED]${NC} ~/.local/share/applications/${dname}.desktop"
    done
fi

# E. Missing VS Code extensions
if [ ${#MISSING_VSCODE_EXTS[@]} -gt 0 ] && command -v code >/dev/null 2>&1; then
    echo -e "\n${CYAN}${BOLD}[+] Installing ${#MISSING_VSCODE_EXTS[@]} missing VS Code extension(s)...${NC}"
    for ext in "${MISSING_VSCODE_EXTS[@]}"; do
        echo -e "  - Installing: ${CYAN}$ext${NC}..."
        code --install-extension "$ext" --force >/dev/null 2>&1 || echo -e "${YELLOW}[WARN] Could not install extension: $ext${NC}"
    done
fi

# F. Zen Browser theme
if [ "$NEED_ZEN_THEME" = true ] && [ -f "$SCRIPT_DIR/setup-zen-browser-theme.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Updating Zen Browser theme...${NC}"
    bash "$SCRIPT_DIR/setup-zen-browser-theme.sh"
fi

# G. YapFast Onyx Glass theme
if [ "$NEED_YAPFAST_THEME" = true ] && command -v yapfast >/dev/null 2>&1 && [ -d "$SCRIPT_DIR/dotfiles/yapfast/onyx-glass" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Installing/updating YapFast Onyx Glass theme...${NC}"
    yapfast theme install "$SCRIPT_DIR/dotfiles/yapfast/onyx-glass" || true
fi

# H. Task Manager hooks
if [ "$NEED_TASK_HOOKS" = true ] && [ -f "$SCRIPT_DIR/setup-task-manager.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Applying Task Manager shell integration...${NC}"
    bash "$SCRIPT_DIR/setup-task-manager.sh" || true
fi

# I. Fast Boot / GPU Anti-Stutter / udev
if [ "$NEED_FAST_BOOT" = true ] && [ -f "$SCRIPT_DIR/setup-fast-boot-shutdown.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Applying missing Fast Boot/Shutdown, udev & GPU tweaks...${NC}"
    bash "$SCRIPT_DIR/setup-fast-boot-shutdown.sh"
fi

# J. Hybrid Laptop SDDM Xsetup patch
if [ "$NEED_HYBRID_SDDM" = true ] && [ -f /usr/share/sddm/scripts/Xsetup ]; then
    echo -e "\n${CYAN}${BOLD}[+] Patching /usr/share/sddm/scripts/Xsetup for hybrid laptop...${NC}"
    sudo sed -i '2a xrandr --setprovideroutputsource 1 0 2>/dev/null || true\nxrandr --auto 2>/dev/null || true' /usr/share/sddm/scripts/Xsetup
fi

# J2. Auto-patch & rebuild 8188eu DKMS Wi-Fi driver for current kernel (e.g. after Linux 7.4+ upgrade)
if [ "$NEED_8188EU_REBUILD" = true ] && [ -f "$SCRIPT_DIR/patch_driver.py" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Patching & rebuilding 8188eu DKMS Wi-Fi driver for kernel $(uname -r)...${NC}"
    for ddir in /usr/src/8188eu-*; do
        [ -d "$ddir" ] || continue
        dver="$(basename "$ddir" | sed 's/^8188eu-//')"
        sudo python3 "$SCRIPT_DIR/patch_driver.py" "$ddir" || true
        sudo dkms remove -m 8188eu -v "$dver" -k "$(uname -r)" 2>/dev/null || true
        sudo dkms install -m 8188eu -v "$dver" -k "$(uname -r)" && sudo modprobe 8188eu 2>/dev/null || echo -e "${YELLOW}[WARN] 8188eu DKMS build failed for $(uname -r)${NC}"
        break
    done
fi

# K. Arabic Keyboard
if [ "$NEED_ARABIC_KB" = true ] && [ -f "$SCRIPT_DIR/setup_arabic_keyboard.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Installing custom Arabic keyboard layout (thal_bksl)...${NC}"
    bash "$SCRIPT_DIR/setup_arabic_keyboard.sh"
fi

# L. Services
if [ ${#NEED_SERVICES[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Enabling disabled services: ${NEED_SERVICES[*]}...${NC}"
    for svc in "${NEED_SERVICES[@]}"; do
        sudo systemctl enable --now "${svc}.service" 2>/dev/null || echo -e "${YELLOW}[WARN] Could not enable ${svc}${NC}"
    done
fi

#-------------------------------------------------------------------------------
# Selective Live Reloads (only for components that actually changed!)
#-------------------------------------------------------------------------------
hypr_exec() {
    local cmd="$1"
    local esc="${cmd//\\/\\\\}"
    esc="${esc//\"/\\\"}"
    if [ "$IS_HYPRLAND" = true ] && [ -x /usr/bin/hyprctl ]; then
        /usr/bin/hyprctl eval "hl.exec_cmd(\"${esc}\")" >/dev/null 2>&1 \
            || /usr/bin/hyprctl dispatch exec "$cmd" >/dev/null 2>&1 \
            || nohup sh -c "$cmd" >/dev/null 2>&1 &
    else
        nohup sh -c "$cmd" >/dev/null 2>&1 &
    fi
}

# Ensure ~/.local/bin symlinks point to our wrappers if deployed
mkdir -p "$HOME/.local/bin"
[ -x "$HOME/.local/share/bin/hyprctl" ] && ln -sf "$HOME/.local/share/bin/hyprctl" "$HOME/.local/bin/hyprctl"
[ -x "$HOME/.local/share/bin/claude-desktop" ] && ln -sf "$HOME/.local/share/bin/claude-desktop" "$HOME/.local/bin/claude-desktop"

if [ "$CHANGED_UI" = true ]; then
    if [ -x "$HOME/.local/share/bin/swwwallbash.sh" ] && [ -f "$HOME/.cache/hyde/wall.set" ]; then
        "$HOME/.local/share/bin/swwwallbash.sh" "$HOME/.cache/hyde/wall.set" >/dev/null 2>&1 || true
    fi
    command -v kbuildsycoca6 >/dev/null 2>&1 && kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    # Re-apply custom Waybar config/style after swwwallbash so wbarconfgen never clobbers custom modules
    if [ -f "$SCRIPT_DIR/dotfiles/waybar/config.jsonc" ]; then
        tmp_wb="$TMP_DIR/waybar_post_wallbash"
        render_expected "$SCRIPT_DIR/dotfiles/waybar/config.jsonc" waybar_cfg "$HOME/.config/waybar/config.jsonc" "$tmp_wb"
        mkdir -p "$HOME/.config/waybar/modules"
        cp -f "$tmp_wb" "$HOME/.config/waybar/config.jsonc"
        [ -f "$SCRIPT_DIR/dotfiles/waybar/style.css" ] && cp -f "$SCRIPT_DIR/dotfiles/waybar/style.css" "$HOME/.config/waybar/style.css"
        CHANGED_WAYBAR=true
    fi
fi

if [ "$CHANGED_DUNST" = true ] || [ "$NEED_DUNSTRC" = true ]; then
    if [ -f "$SCRIPT_DIR/setup-notifications-theme.py" ]; then
        python3 "$SCRIPT_DIR/setup-notifications-theme.py" --auto >/dev/null 2>&1 || true
    fi
    if [ -f "$HOME/.config/dunst/dunst.conf" ] && [ -f "$HOME/.config/dunst/wallbash.conf" ] && command -v envsubst >/dev/null 2>&1; then
        envsubst < "$HOME/.config/dunst/dunst.conf" > "$HOME/.config/dunst/dunstrc"
        envsubst < "$HOME/.config/dunst/wallbash.conf" >> "$HOME/.config/dunst/dunstrc"
    fi
    pkill -x dunst 2>/dev/null || true
    sleep 0.2
    hypr_exec "dunst"
fi

if [ "$CHANGED_WAYBAR" = true ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    echo -e "${CYAN}[*] Restarting Waybar to apply updates...${NC}"
    pkill -x waybar 2>/dev/null || true
    sleep 0.3
    hypr_exec "waybar --config $HOME/.config/waybar/config.jsonc --style $HOME/.config/waybar/style.css"
fi

if [ "$CHANGED_FONT" = true ] && command -v fc-cache >/dev/null 2>&1; then
    echo -e "${CYAN}[*] Refreshing font cache...${NC}"
    fc-cache -f >/dev/null 2>&1 || true
fi

if [ "$CHANGED_HYPR" = true ] && [ "$IS_HYPRLAND" = true ]; then
    echo -e "${CYAN}[*] Reloading Hyprland config...${NC}"
    /usr/bin/hyprctl reload >/dev/null 2>&1 || true
fi

echo -e "\n${GREEN}${BOLD}[✓] Check & Update complete! (${TOTAL_CHANGES} updated, ${SKIP_COUNT} already up to date — skipped)${NC}"
