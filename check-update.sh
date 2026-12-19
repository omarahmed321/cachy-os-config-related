#!/usr/bin/env bash
set -euo pipefail

#===============================================================================
#   CachyOS + Hyprland Smart Check & Incremental Updater (check-update.sh)
#   Checks every package, dotfile, script, theme, and system tweak:
#     - SKIPS everything already installed & up to date (zero wasted work/sudo)
#     - INSTALLS / UPDATES ONLY what is missing or newer in the repo
#     - NEVER overwrites machine-specific files like monitors.conf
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

Smart Check & Incremental Sync/Update for CachyOS + Hyprland dotfiles.
Skips everything already installed & matching, and installs/updates only what is missing or changed.

Options:
  --dry-run, --check-only, -n   Check & report only (make no changes)
  -y, --yes                     Apply all missing/outdated items without prompting
  --no-pull                     Skip automatic git pull from origin
  --no-pkgs, --skip-pkgs        Skip checking/installing pacman/AUR packages
  --no-sys, --skip-sys          Skip checking system tweaks (fast-boot, services, XKB)
  --no-vscode, --skip-vscode    Skip syncing VS Code settings.json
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
# 0. Optional Git Pull (self-updating before checking!)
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
if command -v lspci >/dev/null 2>&1; then
    if lspci | grep -qiE "VGA.*NVIDIA|3D.*NVIDIA"; then
        GPU_VENDOR="NVIDIA"
    elif lspci | grep -qiE "VGA.*AMD|VGA.*ATI|3D.*AMD"; then
        GPU_VENDOR="AMD"
    elif lspci | grep -qiE "VGA.*Intel|3D.*Intel"; then
        GPU_VENDOR="Intel"
    fi
fi

IS_LAPTOP=false
DEVICE_TYPE="Desktop"
if ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then
    IS_LAPTOP=true
    DEVICE_TYPE="Laptop"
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
FILE_SYNC_SRC=()
FILE_SYNC_DST=()
FILE_SYNC_TAG=()     # hypr | waybar | dunst | ui | bin | vscode | swappy | task
FILE_SYNC_MODE=()    # copy | waybar_cfg | hypr_userprefs | chmod_x
FILE_SYNC_STATUS=()  # MISSING | OUTDATED

NEED_ZEN_THEME=false
NEED_YAPFAST_THEME=false
NEED_FAST_BOOT=false
NEED_ARABIC_KB=false
NEED_SERVICES=()
NEED_ANTIGRAVITY_FLAGS=false

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

#-------------------------------------------------------------------------------
# Helper: Compare normalized file vs destination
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
            # Preserve machine-specific initial cursor screen line if present in live userprefs.conf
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
# 2. Check Packages (Fast single pacman -Qq snapshot)
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[1/7] Checking packages...${NC}"
if [ "$CHECK_PKGS" = true ]; then
    declare -A INSTALLED_PKGS=()
    while IFS= read -r p; do
        [ -n "$p" ] && INSTALLED_PKGS["$p"]=1
    done < <(pacman -Qq 2>/dev/null || true)

    pkg_installed_any() {
        local candidate
        for candidate in "$@"; do
            if [ -n "${INSTALLED_PKGS[$candidate]:-}" ]; then
                return 0
            fi
        done
        return 1
    }

    # Core packages (kept in sync with restore_my_setup.sh; hardware-specific 8188eu checked dynamically)
    CORE_PKGS=(
        hyprland waybar dunst rofi kitty firefox zen-browser-bin yapfast-bin code dolphin ark yazi
        7zip resvg zoxide sddm-astronaut-theme trash-cli libreoffice-fresh btop nwg-displays
        swaylock-effects-git wlogout cliphist hyprpicker hyprsunset hyprlock
        grimblast-git slurp swappy jq polkit-kde-agent eza awesome-terminal-fonts
        ttf-meslo-nerd ttf-jetbrains-mono-nerd maplemono-nf blueman bluez bluez-utils
        network-manager-applet brightnessctl pamixer playerctl udiskie
        nwg-look kvantum kvantum-qt5 qt5ct qt6ct qt5-wayland qt6-wayland qt6-5compat
        qt6-virtualkeyboard qt6-multimedia awww parallel pacman-contrib imagemagick
        ffmpegthumbs kde-cli-tools xdg-utils vim bc antigravity antigravity-cli
        prismlauncher cava tk python-gobject libadwaita wtype gnome-keyring
        ttf-cascadia-code-nerd python-pywal oh-my-zsh-git zsh-theme-powerlevel10k
        zsh-autosuggestions zsh-syntax-highlighting zsh-completions wl-clipboard
        qt5-graphicaleffects qt5-quickcontrols qt5-quickcontrols2 seahorse networkmanager
        zenity fastfetch fzf cachyos-fish-config psmisc python dnsmasq hostapd iw sddm
        ananicy-cpp gammastep
    )

    # Check Realtek 8188eu USB Wi-Fi only if that dongle is actually connected
    if command -v lsusb >/dev/null 2>&1 && lsusb | grep -qiE "0bda:(8179|0179)"; then
        CORE_PKGS+=(8188eu-dkms-git)
    fi

    # Dynamic GPU packages
    if [ "$GPU_VENDOR" = "NVIDIA" ]; then
        CORE_PKGS+=(nvidia-utils lib32-nvidia-utils nvidia-settings)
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
            zen-browser-bin)       pkg_installed_any zen-browser-bin zen-browser zen-browser-avx2-bin && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
            yapfast-bin)           pkg_installed_any yapfast-bin yapfast yapfast-git && PKG_OK=$((PKG_OK+1)) || MISSING_PKGS+=("$pkg") ;;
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
# 3. Check Dotfiles & Helper Scripts
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[2/7] Checking Hyprland, Waybar, UI, and helper scripts...${NC}"

# Hyprland (NEVER touch monitors.conf if it already exists!)
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/windowrules.conf" "$HOME/.config/hypr/windowrules.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/userprefs.conf" "$HOME/.config/hypr/userprefs.conf" hypr hypr_userprefs
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/themes/theme.conf" "$HOME/.config/hypr/themes/theme.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/animations.conf" "$HOME/.config/hypr/animations.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/animations/animations-smooth.conf" "$HOME/.config/hypr/animations/animations-smooth.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/animations/animations-optimized.conf" "$HOME/.config/hypr/animations/animations-optimized.conf" hypr copy
check_file_sync "$SCRIPT_DIR/dotfiles/hypr/keybindings.conf" "$HOME/.config/hypr/keybindings.conf" hypr copy
if [ ! -f "$HOME/.config/hypr/monitors.conf" ] && [ -f "$SCRIPT_DIR/dotfiles/hypr/monitors.conf" ]; then
    check_file_sync "$SCRIPT_DIR/dotfiles/hypr/monitors.conf" "$HOME/.config/hypr/monitors.conf" hypr copy
else
    SKIP_COUNT=$((SKIP_COUNT + 1))
    [ "$VERBOSE" = true ] && echo -e "  ${GREEN}[SKIP]${NC} ~/.config/hypr/monitors.conf (machine-specific, preserved)"
fi

# Waybar
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/config.jsonc" "$HOME/.config/waybar/config.jsonc" waybar waybar_cfg
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/style.css" "$HOME/.config/waybar/style.css" waybar copy
check_file_sync "$SCRIPT_DIR/dotfiles/waybar/style.css" "$HOME/.config/waybar/modules/style.css" waybar copy
for mod in workspaces memory cpu network bluetooth battery; do
    check_file_sync "$SCRIPT_DIR/dotfiles/waybar/modules/${mod}.jsonc" "$HOME/.config/waybar/modules/${mod}.jsonc" waybar copy
done
check_file_sync "$SCRIPT_DIR/prayer_times.py" "$HOME/.local/share/bin/prayer_times.py" waybar chmod_x

# Helper scripts & GUI tools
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

# Task Manager tools
for ttool in doing donetask todo rmtask edittask manage_tasks.py task-manager-gui.py; do
    [ -f "$SCRIPT_DIR/$ttool" ] && check_file_sync "$SCRIPT_DIR/$ttool" "$HOME/.local/share/bin/$ttool" task chmod_x
done

# Rofi, GTK, Dolphin, Kvantum, Swappy, Dunst
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/styles/style_5.rasi" "$HOME/.config/rofi/styles/style_5.rasi" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/clipboard.rasi" "$HOME/.config/rofi/clipboard.rasi" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/rofi/rofi.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/rofi.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/gtk/gtk3.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk3.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/gtk/gtk4.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/gtk/gtk4.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/dolphinrc" "$HOME/.config/dolphinrc" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/qt6ct.conf" "$HOME/.config/qt6ct/qt6ct.conf" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/kvconfig.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvconfig.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/dolphin/kvantum.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/kvantum/kvantum.dcol" ui copy
check_file_sync "$SCRIPT_DIR/dotfiles/swappy/config" "$HOME/.config/swappy/config" swappy swappy_cfg
check_file_sync "$SCRIPT_DIR/dotfiles/dunst/dunst.conf" "$HOME/.config/dunst/dunst.conf" dunst copy
check_file_sync "$SCRIPT_DIR/dotfiles/dunst/dunst.dcol" "$HOME/.config/hyde/wallbash/Wall-Dcol/dunst.dcol" dunst copy

# VS Code settings
if [ "$CHECK_VSCODE" = true ]; then
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code - OSS/User/settings.json" "$HOME/.config/Code - OSS/User/settings.json" vscode copy
    check_file_sync "$SCRIPT_DIR/dotfiles/vscode/Code/User/settings.json" "$HOME/.config/Code/User/settings.json" vscode copy
fi

# Antigravity keyring flags
if [ ! -f "$HOME/.config/antigravity-flags.conf" ] || ! grep -q "gnome-libsecret" "$HOME/.config/antigravity-flags.conf" 2>/dev/null \
   || [ ! -f "$HOME/.config/antigravity-ide-flags.conf" ] || ! grep -q "gnome-libsecret" "$HOME/.config/antigravity-ide-flags.conf" 2>/dev/null; then
    NEED_ANTIGRAVITY_FLAGS=true
else
    SKIP_COUNT=$((SKIP_COUNT + 1))
fi

if [ ${#FILE_SYNC_DST[@]} -eq 0 ] && [ "$NEED_ANTIGRAVITY_FLAGS" = false ]; then
    echo -e "  ${GREEN}[SKIP]${NC} All dotfiles & scripts match the repo."
else
    for i in "${!FILE_SYNC_DST[@]}"; do
        st="${FILE_SYNC_STATUS[$i]}"
        col="$YELLOW"
        [ "$st" = "MISSING" ] && col="$MAGENTA"
        echo -e "  ${col}[${st}]${NC} (${FILE_SYNC_TAG[$i]}) ${FILE_SYNC_DST[$i]/#$HOME/\~}"
    done
    [ "$NEED_ANTIGRAVITY_FLAGS" = true ] && echo -e "  ${MAGENTA}[MISSING]${NC} ~/.config/antigravity{,-ide}-flags.conf"
fi

#-------------------------------------------------------------------------------
# 4. Check Zen Browser Theme
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[3/7] Checking Zen Browser Charcoal theme...${NC}"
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
    if command -v zen-browser >/dev/null 2>&1 || [ -x /opt/zen-browser-bin/zen-bin ]; then
        NEED_ZEN_THEME=true
        echo -e "  ${MAGENTA}[MISSING]${NC} Zen Browser profile theme not pre-seeded yet."
    else
        echo -e "  ${DIM}[SKIP] Zen Browser not installed.${NC}"
    fi
else
    for zp in "${ZEN_PROFILES[@]}"; do
        if [ ! -f "$zp/chrome/userChrome.css" ] \
           || ! grep -q "zen-compact-mode-toolbar-background" "$zp/chrome/userChrome.css" 2>/dev/null \
           || ! grep -q "#426B3A" "$zp/chrome/userChrome.css" 2>/dev/null \
           || [ ! -f "$zp/user.js" ] \
           || ! grep -q '"zen.view.use-single-toolbar", false' "$zp/user.js" 2>/dev/null \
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
# 5. Check YapFast Onyx Glass Theme
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[4/7] Checking YapFast Onyx Glass theme...${NC}"
YAP_SRC="$SCRIPT_DIR/dotfiles/yapfast/onyx-glass/theme.json"
YAP_LOCK="$HOME/.local/share/yapfast/themes/lock.json"
if [ -f "$YAP_SRC" ]; then
    if command -v yapfast >/dev/null 2>&1 || printf '%s\n' "${MISSING_PKGS[@]}" | grep -qx "yapfast-bin"; then
        YAP_EXPECTED_SHA="$(sha256sum "$YAP_SRC" | awk '{print $1}')"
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
# 6. Check Fast Boot / Fast Shutdown & GPU Anti-Stutter
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[5/7] Checking Fast Boot/Shutdown & GPU anti-stutter...${NC}"
if [ "$CHECK_SYS" = true ]; then
    FB_MISSING=()
    [ -f /etc/systemd/system.conf.d/10-fast-shutdown.conf ] || FB_MISSING+=(system-timeout)
    [ -f /etc/systemd/user.conf.d/10-fast-shutdown.conf ]   || FB_MISSING+=(user-timeout)
    [ -f /etc/systemd/user/wayland-wm@.service.d/timeout.conf ] || FB_MISSING+=(hypr-exit-timeout)
    if [ "$GPU_VENDOR" = "NVIDIA" ]; then
        [ -f /etc/modprobe.d/nvidia.conf ]             || FB_MISSING+=(nvidia-modprobe)
        [ -f /etc/udev/rules.d/80-nvidia-pm.rules ]    || FB_MISSING+=(nvidia-pm-udev)
        [ -x /usr/local/bin/nvidia-clock-floor.sh ]    || FB_MISSING+=(nvidia-clock-floor)
    fi
    if [ ${#FB_MISSING[@]} -eq 0 ]; then
        SKIP_COUNT=$((SKIP_COUNT + 1))
        echo -e "  ${GREEN}[SKIP]${NC} Fast Boot/Shutdown & ${GPU_VENDOR} anti-stutter already configured."
    else
        NEED_FAST_BOOT=true
        echo -e "  ${MAGENTA}[MISSING]${NC} Fast Boot/GPU items: ${FB_MISSING[*]}"
    fi
else
    echo -e "  ${DIM}[SKIP] System check disabled (--no-sys).${NC}"
fi

#-------------------------------------------------------------------------------
# 7. Check Arabic Keyboard Layout & Core Services
#-------------------------------------------------------------------------------
echo -e "${BLUE}${BOLD}[6/7] Checking Arabic keyboard layout (thal_bksl)...${NC}"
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

echo -e "${BLUE}${BOLD}[7/7] Checking core systemd services...${NC}"
if [ "$CHECK_SYS" = true ]; then
    for svc in NetworkManager bluetooth sddm ananicy-cpp; do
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
TOTAL_CHANGES=$(( ${#MISSING_PKGS[@]} + ${#FILE_SYNC_DST[@]} + ${#NEED_SERVICES[@]} ))
[ "$NEED_ZEN_THEME" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_YAPFAST_THEME" = true ]     && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_FAST_BOOT" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_ARABIC_KB" = true ]         && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))
[ "$NEED_ANTIGRAVITY_FLAGS" = true ] && TOTAL_CHANGES=$((TOTAL_CHANGES + 1))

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

# B. Missing / outdated dotfiles & scripts
if [ ${#FILE_SYNC_DST[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Syncing ${#FILE_SYNC_DST[@]} missing/outdated config file(s)...${NC}"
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

# D. Zen Browser theme
if [ "$NEED_ZEN_THEME" = true ] && [ -f "$SCRIPT_DIR/setup-zen-browser-theme.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Updating Zen Browser theme...${NC}"
    bash "$SCRIPT_DIR/setup-zen-browser-theme.sh"
fi

# E. YapFast Onyx Glass theme
if [ "$NEED_YAPFAST_THEME" = true ] && command -v yapfast >/dev/null 2>&1 && [ -d "$SCRIPT_DIR/dotfiles/yapfast/onyx-glass" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Installing/updating YapFast Onyx Glass theme...${NC}"
    yapfast theme install "$SCRIPT_DIR/dotfiles/yapfast/onyx-glass" || true
fi

# F. Fast Boot / GPU Anti-Stutter
if [ "$NEED_FAST_BOOT" = true ] && [ -f "$SCRIPT_DIR/setup-fast-boot-shutdown.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Applying missing Fast Boot/Shutdown & GPU tweaks...${NC}"
    bash "$SCRIPT_DIR/setup-fast-boot-shutdown.sh"
fi

# G. Arabic Keyboard
if [ "$NEED_ARABIC_KB" = true ] && [ -f "$SCRIPT_DIR/setup_arabic_keyboard.sh" ]; then
    echo -e "\n${CYAN}${BOLD}[+] Installing custom Arabic keyboard layout (thal_bksl)...${NC}"
    bash "$SCRIPT_DIR/setup_arabic_keyboard.sh"
fi

# H. Services
if [ ${#NEED_SERVICES[@]} -gt 0 ]; then
    echo -e "\n${CYAN}${BOLD}[+] Enabling disabled services: ${NEED_SERVICES[*]}...${NC}"
    for svc in "${NEED_SERVICES[@]}"; do
        sudo systemctl enable --now "${svc}.service" 2>/dev/null || echo -e "${YELLOW}[WARN] Could not enable ${svc}${NC}"
    done
fi

#-------------------------------------------------------------------------------
# Selective Live Reloads (only for components that actually changed!)
#-------------------------------------------------------------------------------
if [ "$CHANGED_UI" = true ]; then
    if [ -x "$HOME/.local/share/bin/swwwallbash.sh" ] && [ -f "$HOME/.cache/hyde/wall.set" ]; then
        "$HOME/.local/share/bin/swwwallbash.sh" "$HOME/.cache/hyde/wall.set" >/dev/null 2>&1 || true
    fi
    command -v kbuildsycoca6 >/dev/null 2>&1 && kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
fi

if [ "$CHANGED_DUNST" = true ] && [ -f "$HOME/.config/dunst/dunst.conf" ]; then
    if [ -f "$HOME/.config/dunst/wallbash.conf" ]; then
        envsubst < "$HOME/.config/dunst/dunst.conf" > "$HOME/.config/dunst/dunstrc"
        envsubst < "$HOME/.config/dunst/wallbash.conf" >> "$HOME/.config/dunst/dunstrc"
    fi
    pkill dunst 2>/dev/null || true
    sleep 0.2
    if [ "$IS_HYPRLAND" = true ]; then
        /usr/bin/hyprctl dispatch exec "dunst" >/dev/null 2>&1 || true
    else
        nohup dunst >/dev/null 2>&1 &
    fi
fi

if [ "$CHANGED_WAYBAR" = true ] && [ -n "${WAYLAND_DISPLAY:-}" ]; then
    echo -e "${CYAN}[*] Restarting Waybar to apply updates...${NC}"
    killall waybar 2>/dev/null || true
    sleep 0.3
    nohup waybar --config "$HOME/.config/waybar/config.jsonc" --style "$HOME/.config/waybar/style.css" >/dev/null 2>&1 &
fi

if [ "$CHANGED_HYPR" = true ] && [ "$IS_HYPRLAND" = true ]; then
    echo -e "${CYAN}[*] Reloading Hyprland config...${NC}"
    /usr/bin/hyprctl reload >/dev/null 2>&1 || true
fi

echo -e "\n${GREEN}${BOLD}[✓] Check & Update complete! (${TOTAL_CHANGES} updated, ${SKIP_COUNT} already up to date — skipped)${NC}"
