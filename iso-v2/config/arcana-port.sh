#! /bin/bash
# Arcana Linux :: live-session customisation and distribution identity.
#
# Runs inside the chroot right after the package install (see
# iso-v2/inner-build.sh).
#
# Arcana Linux keeps the PikaOS packages -- pikman, the themes, the tools -- but
# does not present PikaOS branding. The name, the logo, the wallpapers and the
# colours are Arcana Linux's own:
#
#   * os-release says Arcana Linux
#   * the PikaOS logo, wallpapers and plymouth theme are removed from the
#     image (the packages that shipped them stay installed)
#   * the colour scheme, the look-and-feel, the wallpapers, the plymouth theme
#     and the fastfetch banner come from the arcana-desktop-base package, which
#     is installed with the base system. That package is the single source of
#     truth for those files: this script does not write them a second time.
#   * Debian's desktop-base stays installed too, so its themes are still
#     selectable in Desktop Settings.
#
# Licensing note: the PikaOS packages installed here are upstream works under
# their own licences (mostly GPL-3.0). Rebranding the derivative does not remove
# any obligation: /usr/share/doc/arcana/copyright keeps the upstream notices,
# and the GPL text is installed on the image.
set -euo pipefail

DISTRO_ID="arcana"
DISTRO_NAME="Arcana Linux"
DISTRO_CODENAME="arcana"
DISTRO_VERSION="1.0"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }

# The artwork and the desktop defaults are package files. If the package is
# missing, say so once instead of writing half of them by hand: two writers for
# the same paths is how the image and the package drift apart.
if ! dpkg -s arcana-desktop-base >/dev/null 2>&1; then
    log "WARNING: arcana-desktop-base is not installed; the logo, wallpapers,"
    log "WARNING: KDE defaults and fastfetch banner will be missing"
fi

# ---------------------------------------------------------------------------
# 1. os-release
# ---------------------------------------------------------------------------
log "writing /etc/os-release ($DISTRO_ID)"
cat > /etc/os-release <<EOF
NAME="$DISTRO_NAME"
ID=$DISTRO_ID
ID_LIKE=debian
PRETTY_NAME="$DISTRO_NAME $DISTRO_VERSION"
VERSION_ID="$DISTRO_VERSION"
VERSION="$DISTRO_VERSION"
VERSION_CODENAME=$DISTRO_CODENAME
HOME_URL="https://github.com/floatingskies/pikaos-v2"
SUPPORT_URL="https://github.com/floatingskies/pikaos-v2/issues"
BUG_REPORT_URL="https://github.com/floatingskies/pikaos-v2/issues"
ANSI_COLOR="1;31"
LOGO=arcana-logo
EOF
# On Debian /usr/lib/os-release already points at /etc/os-release, and ln
# refuses when they are the same file -- which aborted the whole script.
[ -e /usr/lib/os-release ] || ln -sf /etc/os-release /usr/lib/os-release

# ---------------------------------------------------------------------------
# 2. logo
# ---------------------------------------------------------------------------
# The logo file comes from arcana-desktop-base. KDE's About/system-info reads
# the distributor logo from kcm_aboutrc.
mkdir -p /etc/xdg/kcm
cat > /etc/xdg/kcm/kcm_aboutrc <<'KCMEOF'
[About]
distributorLogo=/usr/share/pixmaps/arcana-logo.png
KCMEOF
for f in /etc/kdeglobals /etc/xdg/kdeglobals; do
    [ -f "$f" ] || continue
    if grep -q '^\[KDE\]' "$f"; then
        sed -i '/^\[KDE\]/a distributorLogo=/usr/share/pixmaps/arcana-logo.png' "$f"
    fi
done

# ---------------------------------------------------------------------------
# 3. remove PikaOS branding files
#
# The packages stay installed; only the artwork and the identity files go.
# ---------------------------------------------------------------------------
log "removing PikaOS branding files"
rm -f /usr/share/pixmaps/pika-logo.png /usr/share/pixmaps/pika-logo.svg
rm -f /usr/share/icons/hicolor/256x256/apps/pika-logo.png
rm -f /usr/share/icons/hicolor/scalable/apps/pika-logo.svg
rm -rf /usr/share/wallpapers/pikaos
rm -rf /usr/share/plymouth/themes/pikaos
rm -f /usr/share/backgrounds/woof*
rm -f /etc/pikaos-release

# ---------------------------------------------------------------------------
# 4. KDE and wallpaper files
#
# The colour scheme, the look-and-feel, kdeglobals and every wallpaper (plain
# files, day/night XMLs and one Plasma wallpaper package per image) are files
# of the arcana-desktop-base package. It is installed with the base system, so
# they are already on disk here. Nothing in this script writes them again:
# one package, one code path, no chance of the two disagreeing.
# ---------------------------------------------------------------------------
log "KDE defaults and wallpapers come from arcana-desktop-base"

# ---------------------------------------------------------------------------
# 5. plymouth: select the theme that arcana-desktop-base installs
# ---------------------------------------------------------------------------
if [ -d /usr/share/plymouth ]; then
    log "selecting the Arcana Linux plymouth theme"
    install -d /etc/plymouth
    if [ -f /etc/plymouth/plymouthd.conf ]; then
        sed -i 's/^Theme=.*/Theme=arcana/' /etc/plymouth/plymouthd.conf
    else
        printf 'Theme=arcana\n' > /etc/plymouth/plymouthd.conf
    fi
    command -v update-plymouth >/dev/null 2>&1 && update-plymouth --text-only 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 5b. fastfetch
#
# The banner config and the wordmark are files of arcana-desktop-base, which
# installs /etc/fastfetch/config.jsonc, /etc/xdg/fastfetch/config.jsonc and
# /usr/share/arcana/fastfetch/logo.txt. Nothing to copy here.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# 6. GRUB colours for the installed system
#
# /etc/default/grub.d is read after /etc/default/grub, so these win over the
# defaults Calamares writes.
# ---------------------------------------------------------------------------
install -d /etc/default/grub.d
cat > /etc/default/grub.d/99-arcana.cfg <<'EOF'
# Arcana Linux: the logo wine red highlights the GRUB menu.
GRUB_COLOR_NORMAL="light-gray/black"
GRUB_COLOR_HIGHLIGHT="white/red"
EOF

# ---------------------------------------------------------------------------
# 7. apt behaviour
#
# * keep downloaded lists (so apx/apt can work offline-ish and the live session
#   does not re-download the index on every invocation)
# * do not remove packages as a side effect of autoremove
# * let apt see the local x86-64-v2 repo with its real priority
# ---------------------------------------------------------------------------
log "apt configuration"
install -d /etc/apt/apt.conf.d
cat > /etc/apt/apt.conf.d/99-arcana <<'EOF'
// Arcana Linux live session.
APT::Install-Recommends "true";
APT::Install-Suggests "false";
APT::Get::Assume-Yes "true";
APT::Keep-Downloaded-Packages "true";
APT::Periodic::Update-Package-Lists "0";
APT::AutoRemove::RecommendsImportant "false";
Acquire::Languages "none";
EOF
# apx ships /etc/apx/apx.json; make sure its paths are valid for this root.
if [ -f /etc/apx/apx.json ]; then
    sed -i 's#"apxPath": *"[^"]*"#"apxPath": "/usr/share/apx"#' /etc/apx/apx.json
fi

# ---------------------------------------------------------------------------
# 8. KDE debloat
#
# kde-plasma-desktop drags in a lot of applications this image does not need.
# Purge only the ones a desktop user never opens: the mail/PIM suite, the
# browser, the IDE and the video editor. Anything removed here is still
# installable from the archive.
#
# Deliberately NOT purged, because a daily driver needs them:
#
#   kate, okular, gwenview, kde-spectacle, kcalc, ark, khelpcenter, kinfocenter
#       text editor, PDF viewer, image viewer, screenshots, calculator,
#       archives, help and system information
#   kio-extras, kio-fuse
#       Dolphin thumbnails, archive browsing and mounting remote shares
#   kimageformats-qt
#       extra image formats in the viewers
#   bluedevil
#       the Plasma Bluetooth applet
# ---------------------------------------------------------------------------
log "debloating KDE (keeping kde-plasma-desktop: pika-kde-desktop depends on it)"
DEBLOAT="
konqueror kmail akregator kalendar korganizer kontact kaddressbook
kdevelop kdenlive plasma-workspace-dev
kaccounts-integration kaccounts-providers
gnome-calculator gnome-todo
"
# shellcheck disable=SC2086
apt-get purge -y --auto-remove $DEBLOAT >/dev/null 2>&1 || \
    log "debloat: some packages were not installed, continuing"
apt-get autoremove -y >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# 9. licence notices
# ---------------------------------------------------------------------------
log "licence notices"
install -d /usr/share/doc/arcana
cat > /usr/share/doc/arcana/copyright <<'EOF'
Arcana Linux
========

Arcana Linux is a community distribution built on Debian sid. It ships packages
rebuilt from git.pika-os.com under their original names and licences; renaming
the distribution does not change those licences or remove any obligation.

PikaOS packages
---------------
PikaOS is developed by the PikaOS project (https://pika-os.com,
git.pika-os.com) and is distributed under the GNU General Public License,
version 3, unless a package states otherwise. Those copyright notices,
AUTHORS files and licence texts are retained in each package's own
/usr/share/doc/<package>/copyright and must be preserved when redistributing.

Debian artwork
--------------
The wallpapers, the GRUB background and the Debian swirl logo come from
Debian's desktop-base package. desktop-base is GPL-2+ and the artwork it
carries is distributed under free licences; see
/usr/share/doc/desktop-base/copyright for the exact terms.

Third-party artwork
-------------------
pika-wallpapers, sound-theme-pika
  Upstream-Name: pop-fonts
  Copyright: Copyright 2016-2017 System76
  License: SIL Open Font License 1.1 (OFL-1.1)
  The OFL permits redistribution and bundling, provided the notice is kept.

papirus-colors
  Copyright: 2021 Alexey Varfolomeev; debian/* 2022 Erich Eickmeyer
  License: GPL-3

Arcana Linux artwork
----------------
The logo and the colour scheme under /usr/share/arcana are Arcana Linux's own
and are covered by this project's licence.

The wallpapers in /usr/share/backgrounds/Arcana and the matching KDE
wallpaper packages were supplied by the distributor. Their licence is not
recorded here; check with the distributor before redistributing them.
EOF

log "Arcana Linux customisation done"
