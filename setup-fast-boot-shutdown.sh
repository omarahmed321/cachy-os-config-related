#!/usr/bin/env bash
set -euo pipefail

#===============================================================================
#   Dynamic Fast Boot, Fast Shutdown & Anti-Stutter Optimizer (CachyOS + Hyprland)
#   Safe on any CachyOS machine (NVIDIA / AMD / Intel, Limine / GRUB / systemd-boot)
#===============================================================================

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

echo -e "${CYAN}${BOLD}[+] Applying dynamic Fast Boot, Fast Shutdown & Anti-Stutter optimizations...${NC}"

# 1. Fast Shutdown timeouts (system, user, Hyprland/uwsm clean exit, Docker)
echo -e "${CYAN}[1/5] Configuring fast systemd shutdown timeouts...${NC}"
sudo mkdir -p /etc/systemd/system.conf.d /etc/systemd/user.conf.d /etc/systemd/user/wayland-wm@.service.d

sudo tee /etc/systemd/system.conf.d/10-fast-shutdown.conf >/dev/null << 'EOF'
[Manager]
DefaultTimeoutStopSec=3s
EOF

sudo tee /etc/systemd/user.conf.d/10-fast-shutdown.conf >/dev/null << 'EOF'
[Manager]
DefaultTimeoutStopSec=3s
EOF

# Ask Hyprland to release DRM cleanly before SIGTERM/SIGKILL to avoid multi-head nvidia-drm flip timeouts
sudo tee /etc/systemd/user/wayland-wm@.service.d/timeout.conf >/dev/null << 'EOF'
[Service]
ExecStop=-/bin/sh -c 'if [ -x /usr/bin/hyprctl ]; then /usr/bin/hyprctl eval "hl.dispatch(hl.dsp.exit())" >/dev/null 2>&1 || /usr/bin/hyprctl dispatch exit >/dev/null 2>&1 || true; fi'
TimeoutStopSec=2s
EOF

# 2. Fast Boot: disable blocking wait-online & Plymouth quit stall, socket-activate Docker
echo -e "${CYAN}[2/5] Disabling blocking boot services (Plymouth wait, NM wait-online, Docker eager boot)...${NC}"
if systemctl list-unit-files NetworkManager-wait-online.service >/dev/null 2>&1; then
    sudo systemctl disable NetworkManager-wait-online.service 2>/dev/null || true
fi

for unit in plymouth-start.service plymouth-quit.service plymouth-quit-wait.service; do
    if systemctl list-unit-files "$unit" >/dev/null 2>&1; then
        sudo systemctl mask "$unit" 2>/dev/null || true
    fi
done

if systemctl list-unit-files docker.service >/dev/null 2>&1; then
    sudo mkdir -p /etc/systemd/system/docker.service.d
    sudo tee /etc/systemd/system/docker.service.d/timeout.conf >/dev/null << 'EOF'
[Service]
TimeoutStopSec=3s
EOF
    if systemctl list-unit-files docker.socket >/dev/null 2>&1; then
        sudo systemctl disable docker.service 2>/dev/null || true
        sudo systemctl enable docker.socket 2>/dev/null || true
    fi
fi

# 3. Bootloader safety (NEVER modify /etc/default/limine, timeout, or run limine-update automatically;
#    only upgrade Limine's Windows Boot Manager entry from direct EFI chainload -> native UEFI efi_boot_entry
#    when supported, preventing Windows reboot/recovery loops and BitLocker PCR4 triggers on dual-boot machines)
echo -e "${CYAN}[3/5] Checking bootloader config & preserving dual-boot entries...${NC}"
LIMINE_CONF=""
for cand in /boot/limine.conf /boot/limine/limine.conf /boot/efi/limine.conf /efi/limine.conf; do
    if sudo test -f "$cand" 2>/dev/null; then
        LIMINE_CONF="$cand"
        break
    fi
done

if [ -d /sys/firmware/efi ] && [ -n "$LIMINE_CONF" ] && command -v efibootmgr >/dev/null 2>&1; then
    WIN_EFI_LABEL="$(efibootmgr 2>/dev/null | sed -n 's/^Boot[0-9A-Fa-f]\{4\}\*[[:space:]]\+\(Windows Boot Manager\).*/\1/p' | head -n1 || true)"
    ESP_ROOT="$(dirname "$LIMINE_CONF")"
    [ "$(basename "$ESP_ROOT")" = "limine" ] && ESP_ROOT="$(dirname "$ESP_ROOT")"
    LIMINE_EFI="$(sudo find "$ESP_ROOT" -maxdepth 4 -type f \( -iname "limine_x64.efi" -o -iname "BOOTX64.EFI" \) 2>/dev/null | while IFS= read -r f; do
        if sudo grep -qa "efi_boot_entry" "$f" 2>/dev/null; then
            echo "$f"
            break
        fi
    done || true)"
    if [ -n "$WIN_EFI_LABEL" ] \
       && [ -n "$LIMINE_EFI" ] \
       && sudo grep -q "Windows Boot Manager" "$LIMINE_CONF" 2>/dev/null; then
        sudo python3 - "$LIMINE_CONF" "$WIN_EFI_LABEL" << 'PYEOF'
from pathlib import Path
import re, shutil, sys

conf = Path(sys.argv[1])
label = sys.argv[2]
with conf.open("r", encoding="utf-8", newline="") as f:
    lines = f.read().splitlines(keepends=True)

out = []
i = 0
changed = 0
while i < len(lines):
    line = lines[i]
    if re.match(r"^\s*/+Windows Boot Manager\s*$", line):
        # Collect this entry's block until next entry header or blank line
        block = [line]
        j = i + 1
        while j < len(lines) and not re.match(r"^\s*/", lines[j]) and lines[j].strip() != "":
            block.append(lines[j])
            j += 1
        block_text = "".join(block)
        if re.search(r"^\s*protocol:\s*(?:efi|efi_chainload|uefi)\s*$", block_text, re.MULTILINE):
            # Preserve header and any comment lines; replace protocol/path with efi_boot_entry
            eol = "\r\n" if block[0].endswith("\r\n") else "\n"
            new_block = [block[0]]
            indent = "\t"
            for bl in block[1:]:
                m = re.match(r"^(\s*)(protocol|path|image_path)\s*:", bl)
                if m:
                    indent = m.group(1) or "\t"
                    continue
                new_block.append(bl)
            new_block.append(f"{indent}protocol: efi_boot_entry{eol}")
            new_block.append(f"{indent}entry: {label}{eol}")
            out.extend(new_block)
            changed += 1
        else:
            out.extend(block)
        i = j
    else:
        out.append(line)
        i += 1

if changed > 0:
    new_text = "".join(out)
    # Sanity-check rewritten config before touching ESP (must remain non-empty and keep Linux entries)
    if new_text.strip() and re.search(r"^\s*/[^\n]+", new_text, re.MULTILINE):
        bak = Path(str(conf) + ".bak_pre_winfix")
        if not bak.exists():
            shutil.copy2(conf, bak)
        tmp = Path(str(conf) + ".tmp_winfix")
        with tmp.open("w", encoding="utf-8", newline="") as f:
            f.write(new_text)
        tmp.replace(conf)
        print(f"    [OK] Upgraded {changed} Windows Boot Manager entry to native UEFI efi_boot_entry (fixes reboot/recovery loop).")
PYEOF
    fi
fi

# 4. CPU performance profile (when power-profiles-daemon is available)
echo -e "${CYAN}[4/5] Setting responsive CPU performance profile...${NC}"
if command -v powerprofilesctl >/dev/null 2>&1; then
    powerprofilesctl set performance 2>/dev/null || true
fi

# 5. Dynamic NVIDIA anti-stutter & PCIe runtime PM fix (desktop vs hybrid laptop aware)
echo -e "${CYAN}[5/5] Checking GPU vendor for anti-stutter tuning...${NC}"
HAS_NVIDIA_GPU=false
HAS_IGPU=false
IS_LAPTOP_DEV=false
if command -v lspci >/dev/null 2>&1; then
    lspci | grep -qiE "(VGA|3D|Display).*NVIDIA" && HAS_NVIDIA_GPU=true
    lspci | grep -qiE "(VGA|3D|Display).*(AMD|ATI|Intel)" && HAS_IGPU=true
fi
ls /sys/class/power_supply/BAT* >/dev/null 2>&1 && IS_LAPTOP_DEV=true

if [ "$HAS_NVIDIA_GPU" = true ] && [ "$IS_LAPTOP_DEV" = true ] && [ "$HAS_IGPU" = true ]; then
    echo -e "${CYAN}    Hybrid NVIDIA laptop detected — enabling DRM modeset & VRAM preservation while keeping RTD3 battery power saving...${NC}"
    sudo tee /etc/modprobe.d/nvidia.conf >/dev/null << 'EOF'
options nvidia_drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1
EOF
    sudo systemctl daemon-reload
elif [ "$HAS_NVIDIA_GPU" = true ]; then
    echo -e "${CYAN}    Desktop NVIDIA GPU detected — configuring DRM, PCIe PM, persistence, and dynamic clock floor...${NC}"
    sudo tee /etc/modprobe.d/nvidia.conf >/dev/null << 'EOF'
options nvidia_drm modeset=1 fbdev=1
options nvidia NVreg_DynamicPowerManagement=0x00 NVreg_PreserveVideoMemoryAllocations=1
EOF

    sudo tee /etc/udev/rules.d/80-nvidia-pm.rules >/dev/null << 'EOF'
ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{power/control}="on"
EOF
    for dev in /sys/bus/pci/devices/*/vendor; do
        [ -f "$dev" ] || continue
        if [ "$(cat "$dev" 2>/dev/null)" = "0x10de" ]; then
            ctrl="$(dirname "$dev")/power/control"
            [ -w "$ctrl" ] || true
            echo on | sudo tee "$ctrl" >/dev/null 2>&1 || true
        fi
    done

    sudo systemctl enable --now nvidia-persistenced.service 2>/dev/null || true

    # Dynamic helper script that reads the current GPU's real max clocks (works on any RTX/GTX GPU)
    sudo tee /usr/local/bin/nvidia-clock-floor.sh >/dev/null << 'NVEOF'
#!/usr/bin/env bash
set -euo pipefail
command -v nvidia-smi >/dev/null 2>&1 || exit 0
nvidia-smi -pm 1 >/dev/null 2>&1 || true

# Skip aggressive clock floor on battery-powered laptops
for bat in /sys/class/power_supply/BAT*; do
    if [ -f "$bat/status" ] && [ "$(cat "$bat/status" 2>/dev/null)" = "Discharging" ]; then
        exit 0
    fi
done

max_gr=$(nvidia-smi --query-gpu=clocks.max.gr --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -dc '0-9')
max_mem=$(nvidia-smi --query-gpu=clocks.max.mem --format=csv,noheader,nounits 2>/dev/null | head -n1 | tr -dc '0-9')

if [ -n "$max_gr" ] && [ "$max_gr" -gt 1200 ]; then
    min_gr=$(( max_gr * 40 / 100 ))
    [ "$min_gr" -lt 900 ] && min_gr=900
    [ "$min_gr" -gt 1400 ] && min_gr=1200
    nvidia-smi -lgc "${min_gr},${max_gr}" >/dev/null 2>&1 || true
fi

if [ -n "$max_mem" ] && [ "$max_mem" -gt 2000 ]; then
    min_mem=$(( max_mem * 55 / 100 ))
    nvidia-smi -lmc "${min_mem},${max_mem}" >/dev/null 2>&1 || true
fi
NVEOF
    sudo chmod +x /usr/local/bin/nvidia-clock-floor.sh

    # Non-blocking async service (does not hold up multi-user.target on boot)
    sudo tee /etc/systemd/system/nvidia-clock-floor.service >/dev/null << 'EOF'
[Unit]
Description=Keep desktop NVIDIA GPU above cold idle clocks for smooth Wayland compositing
After=nvidia-persistenced.service
Wants=nvidia-persistenced.service

[Service]
Type=simple
ExecStart=/usr/local/bin/nvidia-clock-floor.sh

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    sudo systemctl enable --now nvidia-clock-floor.service 2>/dev/null || true
else
    echo -e "${YELLOW}    Non-NVIDIA GPU detected — skipping NVIDIA-specific rules cleanly.${NC}"
    sudo systemctl daemon-reload
fi

# Prevent phantom HID keyboard/mouse reconnect spam on GameSir-Tegenaria Lite (3537:1093)
sudo tee /etc/udev/rules.d/81-gamesir-no-libinput-spam.rules >/dev/null << 'EOF'
SUBSYSTEM=="input", ATTRS{idVendor}=="3537", ATTRS{idProduct}=="1093", ENV{ID_INPUT_JOYSTICK}!="1", ENV{LIBINPUT_IGNORE_DEVICE}="1"
EOF
sudo udevadm control --reload-rules 2>/dev/null || true

systemctl --user daemon-reload 2>/dev/null || true

echo -e "${GREEN}${BOLD}[OK] Fast Boot, Fast Shutdown & Anti-Stutter optimizations applied!${NC}"
