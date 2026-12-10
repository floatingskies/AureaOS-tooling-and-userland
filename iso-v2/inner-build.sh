#! /bin/bash
# Arcana Linux live ISO pipeline. Runs INSIDE the privileged pika-iso-v2 container
# with the project root bind-mounted at /build. UEFI-only, GRUB2 + Debian
# live-boot + xorriso, but the rootfs is built from Debian sid plus the local
# x86-64-v2 PikaOS repo.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck disable=SC1091
. "$HERE/info.sh"

MODE="${MODE:-minimal}"

LIVE_BOOT_PATH="$BUILD/LIVE_BOOT"
LIVE_BOOT_DATA_PATH="$LIVE_BOOT_PATH/data"
LIVE_BOOT_LIVE_PATH="$LIVE_BOOT_DATA_PATH/live"
ROOTFS_PATH="$LIVE_BOOT_PATH/rootfs"
EFIBOOT_IMG="$LIVE_BOOT_PATH/efiboot.img"
GRUB_TMP="$LIVE_BOOT_PATH/grub"
REPO_MNT="/opt/v2repo"

log() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31m!!! %s\033[0m\n' "$*" >&2; exit 1; }

case "$MODE" in
    minimal) PKGS="$BASE_PKGS $INSTALLER_PKGS $CODEC_PKGS" ;;
    full)    PKGS="$BASE_PKGS $INSTALLER_PKGS $FIRMWARE_PKGS $DESKTOP_PKGS $CODEC_PKGS $GAMING_PKGS $WORK_PKGS $CREATIVE_PKGS $PIKA_PKGS $EXTRA_PKGS" ;;
    *)       die "unknown MODE '$MODE' (use minimal|full)" ;;
esac

# ---------------------------------------------------------------------------
# cleanup
# ---------------------------------------------------------------------------
MOUNTS=()
umount_all() {
    set +e
    local m
    for (( idx=${#MOUNTS[@]}-1; idx>=0; idx-- )); do
        m="${MOUNTS[$idx]}"
        umount "$m" 2>/dev/null || umount -lf "$m" 2>/dev/null
    done
}
trap umount_all EXIT

# ---------------------------------------------------------------------------
# 0. index the local x86-64-v2 repo
# ---------------------------------------------------------------------------
log "indexing local v2 repo: $V2_REPO"
[ -d "$V2_REPO/pool/main" ] || die "no v2 packages in $V2_REPO/pool/main (run ../v2/pkg-build.sh first)"
ls "$V2_REPO"/pool/main/*.deb >/dev/null 2>&1 || die "v2 repo has no .deb files"
# v2/ci/repo-index.sh already produced a self-consistent Packages/Packages.gz/
# Release set (Release carries the checksums apt verifies). Regenerating here
# with a different gzip level would change Packages.gz and make apt reject the
# Release hashes ("Hash Sum mismatch"), so only build the index when missing.
if [ ! -s "$V2_REPO/Packages" ] || [ ! -s "$V2_REPO/Packages.gz" ]; then
    log "no prebuilt index in $V2_REPO; generating one"
    (
        cd "$V2_REPO"
        rm -f Packages Packages.gz Release
        dpkg-scanpackages --multiversion pool/main /dev/null > Packages 2>/dev/null
        gzip -9 -kf Packages
    )
fi

# The desktop artwork is now a package, and every recipe installs it. A repo
# built before that package existed would make apt stop the whole install with
# "Unable to locate package", so fail here with the real cause.
grep -q '^Package: arcana-desktop-base$' "$V2_REPO/Packages" 2>/dev/null \
    || die "the v2 repo has no arcana-desktop-base; run v2/build-local.sh (or the 'v2 package builds' workflow) first"
grep -q '^Package: arcana-welcome$' "$V2_REPO/Packages" 2>/dev/null \
    || die "the v2 repo has no arcana-welcome; run v2/build-local.sh (or the 'v2 package builds' workflow) first"

# ---------------------------------------------------------------------------
# 1. bootstrap a minimal Debian sid rootfs
# ---------------------------------------------------------------------------
# Package downloads are kept between builds. The workflow caches these two
# directories, so a warm run does not download the same sid packages again:
#
#   debootstrap cache  the .debs debootstrap fetches for the base system
#   apt cache          every .deb apt installs afterwards (users, desktop)
#
# Both are additive. A sid update only adds files; apt checks the version it
# wants and ignores superseded files, so a stale entry is harmless.
DEBOOTSTRAP_CACHE="$BUILD/cache/debootstrap"
APT_CACHE="$BUILD/cache/apt"
mkdir -p "$DEBOOTSTRAP_CACHE" "$APT_CACHE"

log "debootstrap Debian sid (x86-64 baseline) -> $ROOTFS_PATH"
log "debootstrap cache: $(du -sh "$DEBOOTSTRAP_CACHE" | cut -f1)"
umount_all
rm -rf "$LIVE_BOOT_PATH"
mkdir -p "$ROOTFS_PATH" "$LIVE_BOOT_LIVE_PATH" "$BUILD/output"
debootstrap \
    --arch=amd64 \
    --variant=minbase \
    --components=main,contrib,non-free,non-free-firmware \
    --cache-dir="$DEBOOTSTRAP_CACHE" \
    sid "$ROOTFS_PATH" http://deb.debian.org/debian

# ---------------------------------------------------------------------------
# 2. enter the chroot and install everything
# ---------------------------------------------------------------------------
log "mounting pseudo-filesystems"
install -m 0644 /etc/resolv.conf "$ROOTFS_PATH/etc/resolv.conf"
mkdir -p "$ROOTFS_PATH$REPO_MNT"
mount --bind "$V2_REPO" "$ROOTFS_PATH$REPO_MNT"; MOUNTS+=("$ROOTFS_PATH$REPO_MNT")
mount -t proc proc "$ROOTFS_PATH/proc" -o nosuid,nodev,noexec;   MOUNTS+=("$ROOTFS_PATH/proc")
mount -t sysfs sys "$ROOTFS_PATH/sys" -o nosuid,nodev,noexec,ro; MOUNTS+=("$ROOTFS_PATH/sys")
mount --bind /dev "$ROOTFS_PATH/dev";                            MOUNTS+=("$ROOTFS_PATH/dev")
mount -t tmpfs run "$ROOTFS_PATH/run" -o mode=0755,nosuid,nodev; MOUNTS+=("$ROOTFS_PATH/run")
install -d "$ROOTFS_PATH/opt/aptcache"
mount --bind "$APT_CACHE" "$ROOTFS_PATH/opt/aptcache";          MOUNTS+=("$ROOTFS_PATH/opt/aptcache")

rm -f "$ROOTFS_PATH"/etc/apt/sources.list.d/*
cat > "$ROOTFS_PATH/etc/apt/sources.list" <<EOF
deb http://deb.debian.org/debian sid main contrib non-free non-free-firmware
deb [trusted=yes] file:$REPO_MNT ./
EOF

# Download each package into the cache that survives the build, and retry a
# flaky mirror instead of failing after twenty minutes of work.
install -d "$ROOTFS_PATH/etc/apt/apt.conf.d"
cat > "$ROOTFS_PATH/etc/apt/apt.conf.d/00-arcana-cache" <<'EOF'
// Arcana Linux ISO build: reuse downloaded packages between builds.
Dir::Cache::archives "/opt/aptcache/";
Acquire::Retries "5";
Acquire::http::Timeout "30";
EOF

# Debian's desktop-base supplies the wallpapers, the GRUB background and the
# swirl logo. The PikaOS rebuild of the same package carries PikaOS artwork and
# would replace it, so pin the Debian one. Without this the image can end up
# with no Debian wallpapers at all.
mkdir -p "$ROOTFS_PATH/etc/apt/preferences.d"
cat > "$ROOTFS_PATH/etc/apt/preferences.d/desktop-base" <<'EOF'
Package: desktop-base
Pin: origin deb.debian.org
Pin-Priority: 1001
EOF

log "apt-get install ($MODE packages)"
PKGS_LINE="$(printf '%s' "$PKGS" | tr '\n' ' ')"
if [ "$MODE" = full ]; then APT_OPTS=""; else APT_OPTS="--no-install-recommends"; fi
chroot "$ROOTFS_PATH" /usr/bin/env PKGS="$PKGS_LINE" APT_OPTS="$APT_OPTS" /bin/bash -c '
    set -eo pipefail
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y $APT_OPTS $PKGS
    apt-get clean
' || die "package installation failed"

# ---------------------------------------------------------------------------
# 2b. stage the on-ISO installer (works offline), its desktop launcher and the
#     polkit rule that lets the live user run it without a password prompt.
# ---------------------------------------------------------------------------
# pika-installer-gtk4 owns /usr/bin/pika-install (it ships that path itself),
# so the in-tree CLI installer is staged as pika-install-cli. Installing both
# under the same name is a dpkg conflict and would fail the ISO build.
log "staging the CLI installer (pika-install-cli)"
install -Dm0755 "$ROOT/config/pika-install"    "$ROOTFS_PATH/usr/bin/pika-install-cli"
install -Dm0755 "$ROOT/config/pika-cpuidetect" "$ROOTFS_PATH/usr/bin/pika-cpuidetect"
ln -sf /usr/bin/pika-install-cli "$ROOTFS_PATH/usr/sbin/pika-install-cli"

install -d "$ROOTFS_PATH/usr/share/applications"
cat > "$ROOTFS_PATH/usr/share/applications/pika-install-cli.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Install Arcana Linux (command line)
Name[pt_BR]=Instalar Arcana Linux (linha de comando)
Comment=Install Arcana Linux to your disk (x86-64-v2), text mode
Exec=pkexec /usr/bin/pika-install-cli
Icon=drive-harddisk
Terminal=true
Categories=System;
Keywords=install;installer;setup;
EOF

# ---------------------------------------------------------------------------
# 2c. stage the graphical installer (Calamares) and its launcher
#
# Calamares reads /etc/calamares/settings.conf and /etc/calamares/modules/*.conf
# (the Debian layout). The branding logo is copied from the repo artwork, so
# the installer carries the same mark as the desktop.
# ---------------------------------------------------------------------------
log "staging Calamares (/etc/calamares)"
install -d "$ROOTFS_PATH/etc/calamares"
cp -a "$HERE/config/calamares/." "$ROOTFS_PATH/etc/calamares/"
install -Dm0644 "$ROOT/branding/Arcana.png" \
    "$ROOTFS_PATH/etc/calamares/branding/arcana/logo.png"

log "staging the installer launcher"
install -Dm0755 "$ROOT/config/pika-installer"        "$ROOTFS_PATH/usr/bin/pika-installer"
install -Dm0755 "$ROOT/config/pika-installer-root"   "$ROOTFS_PATH/usr/bin/pika-installer-root"
install -Dm0755 "$ROOT/config/pika-installer-prompt" "$ROOTFS_PATH/usr/bin/pika-installer-prompt"
install -Dm0755 "$ROOT/config/pika-cpu-gate"         "$ROOTFS_PATH/usr/bin/pika-cpu-gate"
install -Dm0755 "$ROOT/config/pika-target-config"    "$ROOTFS_PATH/usr/bin/pika-target-config"

cat > "$ROOTFS_PATH/usr/share/applications/pika-installer.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Install Arcana Linux
Name[pt_BR]=Instalar Arcana Linux
Comment=Install Arcana Linux on this computer (x86-64-v2)
Exec=/usr/bin/pika-installer
Icon=calamares
Terminal=false
Categories=System;
Keywords=install;installer;setup;
EOF

# Offer the installer once per live boot. pika-target-config removes this file
# from the installed system.
install -d "$ROOTFS_PATH/etc/xdg/autostart"
cat > "$ROOTFS_PATH/etc/xdg/autostart/pika-installer-prompt.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Install Arcana Linux
Comment=Offer to install Arcana Linux
Exec=/usr/bin/pika-installer-prompt
Icon=calamares
Terminal=false
OnlyShowIn=KDE;
X-KDE-autostart-after=panel
EOF

# The live user has no password, so polkit must not prompt: allow the sudo
# group to start the two installers without one. Only these two programs are
# allowed, not pkexec in general.
install -d "$ROOTFS_PATH/etc/polkit-1/rules.d"
cat > "$ROOTFS_PATH/etc/polkit-1/rules.d/49-pika-install.rules" <<'EOF'
// Let members of the live "sudo" group launch the installer without a prompt.
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.policykit.exec" &&
        (action.lookup("program") == "/usr/bin/pika-installer-root" ||
         action.lookup("program") == "/usr/bin/pika-install-cli") &&
        subject.isInGroup("sudo")) {
        return polkit.Result.YES;
    }
});
EOF

log "configuring live rootfs"
cat > "$ROOTFS_PATH/root/live.env" <<EOF
LIVE_HOSTNAME='$LIVE_HOSTNAME'
LIVE_USER='$LIVE_USER'
LIVE_UID='$LIVE_UID'
LIVE_GECOS='$LIVE_GECOS'
LIVE_PASS='pika'
EOF
install -m 0755 "$HERE/config/live-setup.sh" "$ROOTFS_PATH/root/live-setup.sh"
chroot "$ROOTFS_PATH" /bin/bash /root/live-setup.sh || die "live-setup failed"

# Distribution identity: os-release, apt behaviour, KDE debloat and the licence
# notices. The artwork, the KDE defaults, the plymouth theme and the fastfetch
# banner are files of the arcana-desktop-base package, so nothing is staged
# here and nothing is copied twice: the package is the only writer.
install -Dm0755 "$HERE/config/arcana-port.sh" "$ROOTFS_PATH/root/arcana-port.sh"
chroot "$ROOTFS_PATH" /bin/bash /root/arcana-port.sh || die "arcana-port failed"

# Daily-driver defaults: zram, sysctls, journal cap, SDDM theme and the
# services a desktop expects on first boot. Copied to the target by the
# installer, so a fresh install is usable immediately.
install -Dm0755 "$HERE/config/pika-qol.sh" "$ROOTFS_PATH/root/pika-qol.sh"
chroot "$ROOTFS_PATH" /bin/bash /root/pika-qol.sh || die "pika-qol failed"

log "resolving kernel + initrd"
ISO_KERNEL="$(basename "$(ls "$ROOTFS_PATH"/boot/vmlinuz-* | head -1)" | sed 's/^vmlinuz-//')"
[ -f "$ROOTFS_PATH/boot/initrd.img-$ISO_KERNEL" ] || die "initrd.img-$ISO_KERNEL not produced"
echo "kernel: $ISO_KERNEL"

umount_all
rm -rf "$ROOTFS_PATH$REPO_MNT" "$ROOTFS_PATH/root/live.env" "$ROOTFS_PATH/root/live-setup.sh" "$ROOTFS_PATH/root/arcana-port.sh" "$ROOTFS_PATH/root/pika-qol.sh"

# ---------------------------------------------------------------------------
# 2d. slim the rootfs before it goes into the squashfs
#
# The ISO is the squashfs plus the kernel and initrd, so every megabyte removed
# here is a megabyte off the download. These are the parts a live image never
# reads:
#
#   * apt lists and the .deb cache -- rebuilt on demand by `apt update`, and
#     the live system has a network or the ISO pool
#   * man pages and info pages -- no man viewer in the image
#   * changelogs and READMEs -- the copyright file is kept, which is the part
#     the licences require
#   * translations other than the shipped languages
#
# Nothing here can break a package: Debian marks all of it as not needed at
# runtime (doc/examples/man are excluded from the essential path).
# ---------------------------------------------------------------------------
log "slimming the rootfs"
slim_rootfs() {
    chroot "$ROOTFS_PATH" /bin/bash -c '
        set -e
        # Not `apt-get clean`: the archive cache is /opt/aptcache, which is
        # carried to the next build. Remove the lists and partial downloads.
        rm -rf /var/lib/apt/lists/*
        rm -rf /var/cache/apt/archives/partial/*
        rm -f  /var/cache/debconf/*.dat-old
        find /var/log -type f -exec truncate -s 0 {} + 2>/dev/null || true
        rm -rf /usr/share/lintian /usr/share/linda
    '

    # Keep each package's copyright file: that is what the licence needs.
    find "$ROOTFS_PATH/usr/share/doc" -mindepth 1 -maxdepth 1 -type d -print0 \
        | xargs -0 -r -n1 sh -c \
            'find "$1" -mindepth 1 ! -name copyright ! -name copyright.gz -delete' _

    rm -rf "$ROOTFS_PATH/usr/share/man"/* "$ROOTFS_PATH/usr/share/info"/*
    rm -rf "$ROOTFS_PATH/usr/share/gtk-doc" "$ROOTFS_PATH/usr/share/help"/*

    # Live languages: English and Brazilian Portuguese. Everything else is a
    # .mo file tree that this image will never show.
    local keep="C en en_GB en_US pt pt_BR"
    local d b k ok
    for d in "$ROOTFS_PATH"/usr/share/locale/*; do
        [ -d "$d" ] || continue
        b="$(basename "$d")"
        ok=0
        for k in $keep; do [ "$b" = "$k" ] && ok=1; done
        [ "$ok" = 1 ] || rm -rf "$d"
    done
}
slim_rootfs

# Keep the download cache from growing without bound: the workflow caches this
# directory, and old debs are never read again.
find "$APT_CACHE" -maxdepth 1 -name '*.deb' -mtime +14 -delete 2>/dev/null || true
# The workflow caches these from outside the container. The build writes them as
# root, so make them readable by the runner user or the cache save is skipped.
chmod -R a+rX "$DEBOOTSTRAP_CACHE" "$APT_CACHE" 2>/dev/null || true
log "rootfs size after slimming: $(du -sh "$ROOTFS_PATH" | cut -f1)"
log "apt cache: $(du -sh "$APT_CACHE" | cut -f1)"

# ---------------------------------------------------------------------------
# 3. squashfs
# ---------------------------------------------------------------------------
log "mksquashfs (zstd-22) -> $LIVE_BOOT_LIVE_PATH/filesystem.squashfs"
rm -f "$LIVE_BOOT_LIVE_PATH/filesystem.squashfs"
mksquashfs \
    "$ROOTFS_PATH" \
    "$LIVE_BOOT_LIVE_PATH/filesystem.squashfs" \
    -noappend \
    -comp zstd \
    -Xcompression-level 22 \
    -b 1M \
    -no-progress
[ -s "$LIVE_BOOT_LIVE_PATH/filesystem.squashfs" ] || die "squashfs was not created"
printf '%s\n' zstd > "$LIVE_BOOT_LIVE_PATH/.comp"
log "squashfs size: $(du -h "$LIVE_BOOT_LIVE_PATH/filesystem.squashfs" | cut -f1)"

# ---------------------------------------------------------------------------
# 4. assemble the GRUB2 ESP (GRUB EFI + kernel + initrd on the FAT partition)
# ---------------------------------------------------------------------------
log "building GRUB2 ESP"
rm -rf "$GRUB_TMP"
mkdir -p "$GRUB_TMP/EFI/BOOT"
cp -f "$ROOTFS_PATH/boot/vmlinuz-$ISO_KERNEL"    "$GRUB_TMP/EFI/vmlinuz"
cp -f "$ROOTFS_PATH/boot/initrd.img-$ISO_KERNEL" "$GRUB_TMP/EFI/initrd"

# Copy grub.cfg and embed it inside a standalone EFI binary, so the ESP needs
# no separate config file: grub-mkstandalone places it at boot/grub/grub.cfg.
# Only grub.cfg goes in the memdisk: kernel and initrd stay as real files in the
# ISO tree. A standalone image carrying the kernel too would exceed the 65535
# block El Torito limit (65535 * 512 = 32 MiB), and xorriso then records a load
# size of 0, which the firmware refuses ("could not read from cdrom").
#
# This binary is the ESP's /EFI/BOOT/BOOTX64.EFI, which is also how firmware with
# no El Torito support boots the image (by mounting the ESP). data/grub/grub.cfg
# locates the ISO9660 medium by file, so the kernel is found on either path.
cp -f "$GRUB_DATA/grub.cfg" "$GRUB_TMP/grub.cfg"
sed -i "s#THE_NAME_OF_CURRENT_ISO_FOR_VENTOY#$ISO_IMAGE.iso#g" "$GRUB_TMP/grub.cfg"
grub-mkstandalone \
    --format=x86_64-efi \
    --output="$GRUB_TMP/EFI/BOOT/BOOTX64.EFI" \
    --modules="part_gpt part_msdos fat exfat ntfs linux normal iso9660 search search_label search_fs_uuid search_fs_file all_video gfxterm gfxmenu font videoinfo echo test configfile serial terminfo" \
    --locales="" \
    --themes="" \
    "boot/grub/grub.cfg=$GRUB_TMP/grub.cfg"

# Kernel and initrd as ordinary files in the ISO tree, which is what GRUB's root
# is when it boots the El Torito image out of this medium (the Debian live
# layout). The copies under EFI/ stay for loaders that boot the kernel
# themselves, such as Ventoy.
install -Dm0644 "$ROOTFS_PATH/boot/vmlinuz-$ISO_KERNEL"    "$LIVE_BOOT_DATA_PATH/boot/vmlinuz"
install -Dm0644 "$ROOTFS_PATH/boot/initrd.img-$ISO_KERNEL" "$LIVE_BOOT_DATA_PATH/boot/initrd.img"

# Boot the ISO9660 copy of BOOTX64.EFI, not the appended partition: with
# -as mkisofs, "--efi-boot --interval:appended_partition_2:all::" emits an
# El Torito UEFI entry with a load size of 0, so the firmware has nothing to
# load ("could not read from cdrom"). A real file in the tree gets a proper
# load size. The appended ESP is kept so Ventoy/other loaders can boot it.
install -Dm0644 "$GRUB_TMP/EFI/BOOT/BOOTX64.EFI" "$LIVE_BOOT_DATA_PATH/EFI/BOOT/BOOTX64.EFI"

# Drop the unpacked rootfs before xorriso to save workspace.
rm -rf "$ROOTFS_PATH"

# +64 MiB margin: BOOTX64.EFI now embeds the kernel+initrd (memdisk), and
# mkfs.vfat/mcopy need slack for FAT32 allocation overhead.
EFI_BOOT_IMAGE_SIZE=$(( $(du -s -B1048576 "$GRUB_TMP" | cut -f1) + 64 ))
rm -f "$EFIBOOT_IMG"
dd if=/dev/zero of="$EFIBOOT_IMG" bs=1M count="$EFI_BOOT_IMAGE_SIZE" status=none
mkfs.vfat -F 32 "$EFIBOOT_IMG" >/dev/null

(
    cd "$GRUB_TMP"
    while IFS= read -r -d '' d; do
        mmd -i "$EFIBOOT_IMG" "::$(printf '%s' "$d" | tr '[:lower:]' '[:upper:]')"
    done < <(find EFI -type d -print0 | sort -z)
    while IFS= read -r -d '' f; do
        mcopy -i "$EFIBOOT_IMG" "$f" "::$(printf '%s' "$f" | tr '[:lower:]' '[:upper:]')"
    done < <(find EFI -type f -print0)
)

# ---------------------------------------------------------------------------
# 5. build the ISO
# ---------------------------------------------------------------------------
log "xorriso -> ISO"
ISO_OUTPUT="$BUILD/output/$ISO_IMAGE.iso"
MD5_OUTPUT="$BUILD/output/$ISO_IMAGE.md5"
ISO_REQUIRED_SECTORS=$(du -s -B2048 "$LIVE_BOOT_DATA_PATH" "$EFIBOOT_IMG" | awk '{ total += $1 } END { print total }')
ISO_AVAILABLE_SECTORS=$(df -P -B2048 "$BUILD/output" | awk 'NR == 2 { print $4 }')
if [ "$ISO_AVAILABLE_SECTORS" -le "$ISO_REQUIRED_SECTORS" ]; then
    die "not enough free space: required ${ISO_REQUIRED_SECTORS}s, available ${ISO_AVAILABLE_SECTORS}s"
fi

rm -f "$ISO_OUTPUT" "$MD5_OUTPUT"
xorriso \
    -as mkisofs \
    -iso-level 3 \
    -V "$ISO_LABEL" \
    -partition_offset 16 \
    -appended_part_as_gpt \
    -no-pad \
    -no-emul-boot \
    -append_partition 2 0xef "$EFIBOOT_IMG" \
    --efi-boot --interval:appended_partition_2:all:: \
    -o "$ISO_OUTPUT" \
    "$LIVE_BOOT_DATA_PATH"

md5sum "$ISO_OUTPUT" > "$MD5_OUTPUT"
log "ISO size: $(du -h "$ISO_OUTPUT" | cut -f1)"
log "done: $ISO_OUTPUT"
ls -lh "$ISO_OUTPUT" "$MD5_OUTPUT"
