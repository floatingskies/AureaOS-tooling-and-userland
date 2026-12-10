#! /bin/bash
# AureaOS :: live-session customisation and distribution identity.
#
# Runs inside the chroot right after the package install (see
# iso-v2/inner-build.sh).
#
# AureaOS keeps the PikaOS packages -- pikman, the themes, the tools -- but
# does not present PikaOS branding. The name, the logo, the wallpapers and the
# colours are AureaOS's own:
#
#   * os-release says AureaOS
#   * the PikaOS logo, wallpapers and plymouth theme are removed from the
#     image (the packages that shipped them stay installed)
#   * the desktop uses a Breeze Dark scheme in the logo colours and an AureaOS
#     look-and-feel
#   * the default wallpaper is Debian's FuturePrototype theme: the swirl,
#     without the Debian wordmark. desktop-base supplies every Debian theme,
#     so the user can pick another one in Desktop Settings.
#
# Licensing note: the PikaOS packages installed here are upstream works under
# their own licences (mostly GPL-3.0). Rebranding the derivative does not remove
# any obligation: /usr/share/doc/aureaos/copyright keeps the upstream notices,
# and the GPL text is installed on the image.
set -euo pipefail

DISTRO_ID="aureaos"
DISTRO_NAME="AureaOS"
DISTRO_CODENAME="aurea"
DISTRO_VERSION="1.0"
ASSETS="/usr/share/aureaos"

log() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }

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
ANSI_COLOR="1;36"
LOGO=aureaos-logo
EOF
# On Debian /usr/lib/os-release already points at /etc/os-release, and ln
# refuses when they are the same file -- which aborted the whole script.
[ -e /usr/lib/os-release ] || ln -sf /etc/os-release /usr/lib/os-release

# ---------------------------------------------------------------------------
# 2. logo
# ---------------------------------------------------------------------------
log "installing the AureaOS logo"
if [ -f "$ASSETS/branding/logo.png" ]; then
    install -Dm0644 "$ASSETS/branding/logo.png" /usr/share/pixmaps/aureaos-logo.png
    install -Dm0644 "$ASSETS/branding/logo.png" \
        /usr/share/icons/hicolor/256x256/apps/aureaos-logo.png
fi

# KDE's About/system-info reads the distributor logo from kcm_aboutrc.
mkdir -p /etc/xdg/kcm
cat > /etc/xdg/kcm/kcm_aboutrc <<'KCMEOF'
[About]
distributorLogo=/usr/share/pixmaps/aureaos-logo.png
KCMEOF
for f in /etc/kdeglobals /etc/xdg/kdeglobals; do
    [ -f "$f" ] || continue
    if grep -q '^\[KDE\]' "$f"; then
        sed -i '/^\[KDE\]/a distributorLogo=/usr/share/pixmaps/aureaos-logo.png' "$f"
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
# 4. KDE: logo colour scheme, AureaOS look-and-feel, Debian wallpaper
# ---------------------------------------------------------------------------
log "KDE defaults: red accents, Debian swirl wallpaper"
install -Dm0644 "$ASSETS/AureaOS.colors" /usr/share/color-schemes/AureaOS.colors
install -d /usr/share/plasma/look-and-feel
rm -rf /usr/share/plasma/look-and-feel/org.aureaos.desktop
cp -a "$ASSETS/look-and-feel/org.aureaos.desktop" /usr/share/plasma/look-and-feel/
install -Dm0644 "$ASSETS/kdeglobals" /etc/xdg/kdeglobals

# ---------------------------------------------------------------------------
# 4b. AureaOS wallpapers
#
# The images in the repo's wallpapers/ folder are installed twice:
#
#   /usr/share/backgrounds/AureaOS/   plain files, plus the day/night XMLs
#                                      with their paths rewritten
#   /usr/share/wallpapers/AureaOS-*   one KDE wallpaper package per image, so
#                                      each one is selectable in Desktop
#                                      Settings
#
# Debian's desktop-base themes stay installed and selectable next to them.
# ---------------------------------------------------------------------------
WALLPAPERS="/usr/share/aureaos/wallpapers"
if [ -d "$WALLPAPERS" ]; then
    log "installing the AureaOS wallpapers"
    install -d /usr/share/backgrounds/AureaOS
    for img in "$WALLPAPERS"/*.jpg "$WALLPAPERS"/*.jpeg "$WALLPAPERS"/*.webp \
               "$WALLPAPERS"/*.png; do
        [ -f "$img" ] || continue
        install -m0644 "$img" "/usr/share/backgrounds/AureaOS/$(basename "$img")"
    done

    # Day/night pairs. The XMLs name /usr/share/backgrounds/floatfin, which is
    # not where the images live here, so rewrite the paths.
    if [ -d "$WALLPAPERS/dynamic" ]; then
        install -d /usr/share/backgrounds/AureaOS/dynamic
        for xml in "$WALLPAPERS"/dynamic/*.xml; do
            [ -f "$xml" ] || continue
            sed 's#/usr/share/backgrounds/floatfin/#/usr/share/backgrounds/AureaOS/#g' \
                "$xml" > "/usr/share/backgrounds/AureaOS/dynamic/$(basename "$xml")"
        done
    fi

    # One KDE wallpaper package per image, in the same layout Debian's
    # desktop-base uses (metadata.json + contents/images).
    for img in /usr/share/backgrounds/AureaOS/*.jpg \
               /usr/share/backgrounds/AureaOS/*.jpeg \
               /usr/share/backgrounds/AureaOS/*.webp \
               /usr/share/backgrounds/AureaOS/*.png; do
        [ -f "$img" ] || continue
        base="$(basename "$img")"
        stem="${base%.*}"
        slug="$(printf '%s' "$stem" | tr '[:upper:] ' '[:lower:]-')"
        name="$(printf '%s' "$stem" | tr '-' ' ')"
        pkg="/usr/share/wallpapers/AureaOS-$slug"
        install -d "$pkg/contents/images"
        install -m0644 "$img" "$pkg/contents/images/$base"
        cat > "$pkg/metadata.json" <<JSON
{
    "KPlugin": {
        "Id": "AureaOS-$slug",
        "Name": "AureaOS: $name",
        "License": "unknown"
    }
}
JSON
    done

    # Day/night pair, and the default wallpaper. The late-morning image is the
    # light one, the evening image is the dark one. Plasma 6.4 and later
    # switch between them by time of day. Both folders must hold the same
    # file name.
    day=/usr/share/backgrounds/AureaOS/late-morning.png
    night=/usr/share/backgrounds/AureaOS/evening.png
    if [ -f "$day" ] && [ -f "$night" ]; then
        pkg=/usr/share/wallpapers/AureaOS-late-morning
        install -d "$pkg/contents/images" "$pkg/contents/images_dark"
        install -m0644 "$day" "$pkg/contents/images/late-morning.png"
        install -m0644 "$night" "$pkg/contents/images_dark/late-morning.png"
        cat > "$pkg/metadata.json" <<'JSON'
{
    "KPackageStructure": "Plasma/Wallpaper",
    "KPlugin": {
        "Id": "AureaOS-late-morning",
        "Name": "AureaOS: Late Morning",
        "Description": "Late morning by day, evening at night",
        "Version": "1.0",
        "ServiceTypes": ["Plasma/Wallpaper"]
    },
    "X-Plasma-API-Minimum-Version": "6.0"
}
JSON
    fi
fi

# ---------------------------------------------------------------------------
# 5. plymouth theme
# ---------------------------------------------------------------------------
if [ -d /usr/share/plymouth ]; then
    log "installing the AureaOS plymouth theme"
    install -d /usr/share/plymouth/themes/aureaos
    install -m0644 "$ASSETS/plymouth/aureaos.plymouth" /usr/share/plymouth/themes/aureaos/
    install -m0644 "$ASSETS/plymouth/aureaos.script" /usr/share/plymouth/themes/aureaos/
    if [ -f /usr/share/pixmaps/aureaos-logo.png ]; then
        install -m0644 /usr/share/pixmaps/aureaos-logo.png \
            /usr/share/plymouth/themes/aureaos/logo.png
    fi
    install -d /etc/plymouth
    if [ -f /etc/plymouth/plymouthd.conf ]; then
        sed -i 's/^Theme=.*/Theme=aureaos/' /etc/plymouth/plymouthd.conf
    else
        printf 'Theme=aureaos\n' > /etc/plymouth/plymouthd.conf
    fi
    command -v update-plymouth >/dev/null 2>&1 && update-plymouth --text-only 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 5b. fastfetch: the AureaOS banner
#
# Debian's fastfetch ships no logo of its own and reads LOGO= from os-release
# only as a hint. The config below points it at the AureaOS wordmark in plain
# text, so it renders in any terminal, over SSH and in a TTY. The same files
# are in the aureaos-desktop-base package; installing them here keeps a
# minimal ISO branded even when that package is not in the recipe.
# ---------------------------------------------------------------------------
if [ -d "$ASSETS/fastfetch" ]; then
    log "installing the AureaOS fastfetch banner"
    install -Dm0644 "$ASSETS/fastfetch/logo.txt" /usr/share/aureaos/fastfetch/logo.txt
    install -Dm0644 "$ASSETS/fastfetch/config.jsonc" /etc/fastfetch/config.jsonc
    install -Dm0644 "$ASSETS/fastfetch/config.jsonc" /etc/xdg/fastfetch/config.jsonc
fi

# ---------------------------------------------------------------------------
# 6. GRUB colours for the installed system
#
# /etc/default/grub.d is read after /etc/default/grub, so these win over the
# defaults Calamares writes.
# ---------------------------------------------------------------------------
install -d /etc/default/grub.d
cat > /etc/default/grub.d/99-aureaos.cfg <<'EOF'
# AureaOS: the logo cyan highlights the GRUB menu.
GRUB_COLOR_NORMAL="light-gray/black"
GRUB_COLOR_HIGHLIGHT="white/cyan"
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
cat > /etc/apt/apt.conf.d/99-aureaos <<'EOF'
// AureaOS live session.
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
install -d /usr/share/doc/aureaos
cat > /usr/share/doc/aureaos/copyright <<'EOF'
AureaOS
========

AureaOS is a community distribution built on Debian sid. It ships packages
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

AureaOS artwork
----------------
The logo and the colour scheme under /usr/share/aureaos are AureaOS's own
and are covered by this project's licence.

The wallpapers in /usr/share/backgrounds/AureaOS and the matching KDE
wallpaper packages were supplied by the distributor. Their licence is not
recorded here; check with the distributor before redistributing them.
EOF

log "AureaOS customisation done"
