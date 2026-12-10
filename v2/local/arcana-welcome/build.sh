#!/usr/bin/env bash
# Build the Arcana Linux welcome package: arcana-welcome.
#
# It carries the first-login welcome window, its desktop and autostart entries,
# and a one-shot system service that adds the Flathub remote on the first boot
# of an installed system. Everything is data and shell, so the package builds
# on any host with dpkg-deb.
#
#   v2/local/arcana-welcome/build.sh [--out DIR] [--version X] [--stage-only]
#
# Default output: v2/repo/pool/main, the pool repo-index.sh and the ISO read.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
NAME="arcana-welcome"
VERSION="1.0.0"
OUT="$ROOT/v2/repo/pool/main"
STAGE_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --out)        OUT="${2:?--out needs a directory}"; shift 2 ;;
        --version)    VERSION="${2:?--version needs a value}"; shift 2 ;;
        --stage-only) STAGE_ONLY=1; shift ;;
        -h|--help)    sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

die() { printf '!!! %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

FILES="$HERE/files"
for f in arcana-welcome arcana-welcome-autostart arcana-welcome.desktop \
         arcana-welcome-autostart.desktop arcana-firstboot \
         arcana-firstboot.service; do
    [ -f "$FILES/$f" ] || die "$FILES/$f is missing"
done
[ -f "$ROOT/branding/Arcana.png" ] || die "branding/Arcana.png is missing"

STAGE="$(mktemp -d)"
if [ "$STAGE_ONLY" = 1 ]; then
    trap ':' EXIT
else
    trap 'rm -rf "$STAGE"' EXIT
fi
PKG="$STAGE/$NAME"
install -d "$PKG/DEBIAN"

log "staging the welcome window"
install -Dm0755 "$FILES/arcana-welcome" "$PKG/usr/bin/arcana-welcome"
install -Dm0755 "$FILES/arcana-welcome-autostart" "$PKG/usr/bin/arcana-welcome-autostart"
install -Dm0644 "$FILES/arcana-welcome.desktop" \
    "$PKG/usr/share/applications/arcana-welcome.desktop"
install -Dm0644 "$FILES/arcana-welcome-autostart.desktop" \
    "$PKG/etc/xdg/autostart/arcana-welcome.desktop"
install -Dm0644 "$ROOT/branding/Arcana.png" "$PKG/usr/share/pixmaps/arcana-logo.png"

log "staging the first boot service"
install -Dm0755 "$FILES/arcana-firstboot" "$PKG/usr/libexec/arcana-firstboot"
install -Dm0644 "$FILES/arcana-firstboot.service" \
    "$PKG/usr/lib/systemd/system/arcana-firstboot.service"
install -d "$PKG/etc/systemd/system/multi-user.target.wants"
ln -s /usr/lib/systemd/system/arcana-firstboot.service \
    "$PKG/etc/systemd/system/multi-user.target.wants/arcana-firstboot.service"

INSTALLED_SIZE="$(du -sk "$PKG" | cut -f1)"
cat > "$PKG/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION
Section: admin
Priority: optional
Architecture: all
Installed-Size: $INSTALLED_SIZE
Depends: kdialog, konsole, plasma-discover, xdg-utils, flatpak
Recommends: pikman
Maintainer: Arcana Linux <arcana@localhost>
Description: first-run welcome window for Arcana Linux
 Offers the first-login welcome window with system update, software,
 look and feel, container apps and help. Also runs the one-time first boot
 setup, which adds the Flathub remote.
EOF

if [ "$STAGE_ONLY" = 1 ]; then
    printf '%s\n' "$PKG"
    exit 0
fi

command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb is not installed (use --stage-only)"
mkdir -p "$OUT"
DEB="$OUT/${NAME}_${VERSION}_all.deb"
rm -f "$DEB"
dpkg-deb --build --root-owner-group "$PKG" "$DEB" >/dev/null
dpkg-deb --info "$DEB" >/dev/null || die "the built deb is not readable"
log "built $DEB ($(du -h "$DEB" | cut -f1))"
printf '%s\n' "$DEB"
