#!/bin/bash
# Arcana Linux :: daily-driver defaults
#
# Runs inside the live rootfs chroot (see iso-v2/inner-build.sh). Everything
# written here is copied to the installed system by the installer, so a fresh
# install is usable on first boot: compressed swap, an OOM guard, audio,
# Bluetooth, printing, firmware updates and gaming sysctls.
set -euo pipefail

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }

# ---------------------------------------------------------------------------
# 1. compressed swap in RAM
#
# The target hardware is Nehalem..Ivy Bridge, often with 4-8G of RAM. zram
# gives it swap without touching the disk, which keeps the desktop responsive
# when a browser and a game are open at the same time.
# ---------------------------------------------------------------------------
log "zram swap"
cat > /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 4096)
compression-algorithm = zstd
swap-priority = 100
EOF

# ---------------------------------------------------------------------------
# 2. kernel tunables
#
# swappiness 100 and page-cluster 0 are the recommended pair for zram: swap
# out early, in small units. max_map_count is what Proton games need.
# ---------------------------------------------------------------------------
log "sysctl defaults"
cat > /etc/sysctl.d/99-arcana.conf <<'EOF'
# Arcana Linux desktop defaults.
vm.swappiness = 100
vm.page-cluster = 0
vm.max_map_count = 2147483642
fs.inotify.max_user_watches = 524288
EOF

# ---------------------------------------------------------------------------
# 3. journal size
#
# A 200M cap keeps /var/log from growing without bound on a small disk.
# ---------------------------------------------------------------------------
log "journal size limit"
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/00-arcana.conf <<'EOF'
[Journal]
SystemMaxUse=200M
EOF

# ---------------------------------------------------------------------------
# 4. SDDM theme
#
# The live session autologins through 10-pika-live.conf; this file is the
# theme and stays on the installed system.
# ---------------------------------------------------------------------------
log "SDDM theme"
mkdir -p /etc/sddm.conf.d
cat > /etc/sddm.conf.d/00-arcana.conf <<'EOF'
[Theme]
Current=breeze

[General]
Numlock=on
EOF

# ---------------------------------------------------------------------------
# 5. services a desktop expects on first boot
#
# Enabling here creates the wants/ symlinks in the live rootfs, which the
# installer copies. Calamares enables the same units again in the target.
# ---------------------------------------------------------------------------
log "enabling desktop services"
for unit in \
    NetworkManager.service \
    sddm.service \
    bluetooth.service \
    cups.service \
    avahi-daemon.service \
    fstrim.timer \
    systemd-timesyncd.service \
    power-profiles-daemon.service \
    earlyoom.service \
    fwupd.service
do
    systemctl enable "$unit" >/dev/null 2>&1 || true
done
systemctl set-default graphical.target >/dev/null 2>&1 || true

log "daily-driver defaults done"
