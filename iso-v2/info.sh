#! /bin/bash
# Common variables for the Arcana Linux live ISO build.
#
# Method adapted from PikaOS images/live-iso-kde (git.pika-os.com):
#   UEFI-only, mksquashfs zstd-22, xorriso appended GPT EFI partition.
# Difference: the live rootfs boots via GRUB2 + Debian live-boot (instead of
# rEFInd + booster), and is Debian sid (x86-64 baseline) plus PikaOS components
# rebuilt for x86-64-v2 (see ../v2), instead of the v3 PikaOS nest image.

HERE="${HERE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
ROOT="${ROOT:-$(cd "$HERE/.." && pwd)}"

export ISO_DISTNAME="Arcana Linux"
# ISO_IMAGE is a file name, so it uses a slug without spaces.
export ISO_SLUG="Arcana"
export ISO_DESKTOP="KDE"
export ISO_ARCH="amd64"
export ISO_RELEASE="1.0"
export ISO_PATCH="1"
ISO_DATE="$(date +%y.%m.%d)"
export ISO_DATE
export ISO_LABEL="ARCANA $ISO_DATE $ISO_PATCH"
ISO_IMAGE="$ISO_SLUG-$ISO_DESKTOP-$ISO_RELEASE-$ISO_ARCH-$(date +%F)-$ISO_PATCH"
export ISO_IMAGE

export LIVE_HOSTNAME="arcana"
export LIVE_USER="arcana"
export LIVE_UID=1001
export LIVE_GECOS="Arcana Linux Live User"

export BUILD="$HERE/build"
export ROOTFS="$BUILD/rootfs"
export LIVE_PATH="$BUILD/live"
export EFIBOOT_IMG="$BUILD/efiboot.img"
export V2_REPO="$ROOT/v2/repo"
export GRUB_DATA="$HERE/data/grub"
export OUTPUT="$BUILD/output"

# Kernel shipped on the ESP, resolved after the rootfs is built.
export ISO_KERNEL="${ISO_KERNEL:-}"

# Packages installed into the live rootfs. Base = Debian sid (baseline x86-64,
# v2-safe). PikaOS-specific packages come from the local v2 repo. Desktop
# packages are appended depending on MODE.
# arcana-desktop-base (from the v2 repo) carries the logo, the wallpapers, the
# KDE defaults, the plymouth theme and the fastfetch banner. It is in the base
# set, not only in the desktop set, because arcana-port.sh no longer writes
# those files itself: the package is the one writer, for both recipes.
export BASE_PKGS="
systemd systemd-sysv init udev dbus
kmod apt apt-utils sudo
kbd console-setup console-setup-linux locales tzdata
ca-certificates curl wget gnupg
iproute2 iputils-ping dhcpcd-base
pciutils usbutils
e2fsprogs util-linux mount
linux-image-amd64
initramfs-tools
busybox
lvm2 libdevmapper1.02.1 libdevmapper-event1.02.1 binutils console-data lz4
live-boot live-boot-initramfs-tools
arcana-desktop-base arcana-welcome
"

export FIRMWARE_PKGS="
firmware-linux
intel-microcode
amd64-microcode
"

# Codecs. Only what Debian sid ships: the gstreamer plugins plus
# libavcodec-extra cover the formats sid can decode. DVD (libdvdcss2) and
# handbrake-gtk come from deb-multimedia, which is deliberately not used -- its
# keyring does not configure cleanly in this rootfs and it is a third-party repo.
export CODEC_PKGS="
gstreamer1.0-libav gstreamer1.0-plugins-bad
gstreamer1.0-plugins-ugly gstreamer1.0-plugins-good
gstreamer1.0-pipewire
libavcodec-extra
"

# The desktop, plus what a daily driver needs on first boot. The rule for this
# list: if a normal user would open it in the first week, it is here.
#
#   audio        pipewire + wireplumber (Plasma 6 default), Bluetooth codecs
#   network      NetworkManager applet, firewall settings
#   files        Dolphin, Ark, Kate, Okular, Gwenview, Spectacle, KCalc
#   printing     CUPS, the KDE print manager, Avahi discovery
#   updates      Discover + PackageKit, firmware updates through fwupd
#   hardware     power profiles, Intel thermal daemon, screen lock, KScreen
#   gaming       gamemode, MangoHud, vkBasalt, GOverlay
#   browser      Firefox ESR (Debian's long-support build)
#   fonts        Noto + colour emoji, so CJK and emoji render out of the box
#   comfort      zram swap, earlyoom, xdg-user-dirs, KWallet PAM unlock
#
export DESKTOP_PKGS="
kde-plasma-desktop sddm sddm-theme-debian-breeze desktop-base
konsole dolphin plasma-nm plasma-pa kde-config-gtk-style
systemsettings kwin-x11 kwin-wayland qt6-wayland
xserver-xorg xserver-xorg-video-all xserver-xorg-input-all
kde-cli-tools kscreen powerdevil kde-config-screenlocker plasma-firewall
breeze breeze-gtk-theme
kio-extras kio-fuse
kate okular gwenview kde-spectacle kcalc ark khelpcenter kinfocenter
print-manager kdeconnect
plasma-discover plasma-discover-backend-flatpak plasma-discover-backend-fwupd
xdg-desktop-portal xdg-desktop-portal-kde
pipewire wireplumber pipewire-pulse libspa-0.2-bluetooth
bluedevil bluez
firefox-esr
fonts-noto fonts-noto-color-emoji
cups system-config-printer avahi-daemon
fwupd power-profiles-daemon thermald
xdg-user-dirs libpam-kwallet5
man-db bash-completion htop nano
systemd-zram-generator earlyoom
flatpak uidmap
"

# Gaming. Everything here is in Debian sid. Steam is not, so Discover installs
# it from Flathub. Wine and Lutris cover the non-Steam library.
export GAMING_PKGS="
gamemode mangohud vkbasalt goverlay
gamescope wine wine64 winetricks lutris
"

# Work essentials. LibreOffice Writer and Calc, not the whole suite: the
# database and the maths editor are a large download for something most users
# never open, and both stay installable from Debian.
#
# These are Debian's packages, built at Debian's x86-64 baseline. They need no
# AVX2, so they run on every v2 CPU. Rebuilding an office suite for v2 is not
# worth the build time; the point of v2 is that the baseline build already
# works here.
export WORK_PKGS="
libreoffice-writer libreoffice-calc
"

# Creative essentials: pixel and vector art, video capture. Same reasoning as
# WORK_PKGS: Debian's builds are baseline x86-64 and run on v2.
export CREATIVE_PKGS="
krita gimp obs-studio
"

# Extra software that a plain Debian install and PikaOS do not bring. Every
# package below is in Debian sid, so no extra repository is needed.
#
#   monitors     btop, fastfetch, nvtop
#   shell        bat, fzf, ripgrep, fd-find, zoxide, micro
#   system care  timeshift, deja-dup, gufw, gparted, gnome-disk-utility
#   drives       smartmontools, nvme-cli
#   power        powertop, irqbalance
#   apps         mpv, yt-dlp, keepassxc, syncthing, flatseal
#   containers   distrobox, podman
#   virtual      virt-manager, qemu-system-x86
export EXTRA_PKGS="
btop fastfetch nvtop
bat fzf ripgrep fd-find zoxide micro
timeshift deja-dup gufw gparted gnome-disk-utility
smartmontools nvme-cli
powertop irqbalance
mpv yt-dlp keepassxc syncthing flatseal
distrobox podman
virt-manager qemu-system-x86
"

# PikaOS branding, KDE customisations and the PikaOS tool suite, all rebuilt for
# x86-64-v2 and installed from the local v2 repo (see v2/ci/packages.tsv for the
# fleet and why some entries are parked).
#
# This is the *buildable against plain Debian sid* subset: packages whose Depends
# chain only needs sid are included. Several PikaOS packages are deliberately
# absent because they depend on KF5/otter/pik-only helpers that sid no longer
# ships (pika-kde-desktop, pika-shell-profile-*, pika-kernel-manager,
# pika-device-manager, pika-first-setup-gtk4, plymouth-theme-pika,
# pikman-update-manager, plasma-supergfxctl, falcond-gui). pika-welcome is
# replaced by arcana-welcome, which ships in this repo. Those still build as
# standalone v2 debs; they are just not part of the full ISO recipe until their
# dependency closure is ported to KF6/sid.
#
# pika-installer-gtk4 is absent on purpose: Calamares is the graphical
# installer (iso-v2/config/calamares), and a second installer in the menu would
# only confuse the user. The text-mode installer is staged separately as
# pika-install-cli.
# Only packages that v2/ci/packages.tsv actually builds are listed here. A
# name that the fleet does not build is not in the v2 repo, so apt stops the
# whole install with "Unable to locate package".
export PIKA_PKGS="
pika-wallpapers sound-theme-pika papirus-colors plymouth-theme-pika
pika-kde-settings
pikman apx
pika-apx-configs pika-sources
"

# Installer + offline tooling. The installed system is produced by unpacking
# the live squashfs, so these packages end up both on the ISO and in the target.
#
# Calamares is the graphical installer. Its Debian package needs kpmcore and
# Qt6/KF6 (pulled automatically), plus the QML modules listed here: the package
# only Recommends one of them, and the minimal recipe installs no recommends.
#
# The rest is what Calamares drives: partitioning (gdisk/parted/dosfstools),
# squashfs unpacking (squashfs-tools/rsync), GRUB (common + both platforms),
# EFI NVRAM (efibootmgr), dual-boot detection (os-prober), polkit (pkexec) and
# dialogs for the live launcher (kdialog/zenity).
export INSTALLER_PKGS="
calamares python3
qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts
qml6-module-qtquick-templates qml6-module-qtquick-window
qml6-module-qtqml-workerscript
squashfs-tools rsync mtools e2fsprogs
btrfs-progs xfsprogs cryptsetup cryptsetup-initramfs
gdisk parted dosfstools fdisk efibootmgr os-prober
grub-common grub-efi-amd64-bin grub-pc-bin
pkexec polkitd zenity kdialog
"

# Packages for the on-ISO pool (installer may need them without network).
export POOL_PKGS="
efibootmgr grub-efi-amd64-bin
"
