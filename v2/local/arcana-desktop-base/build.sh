#!/usr/bin/env bash
# Build the Arcana Linux desktop-base package: arcana-desktop-base.
#
# This is Arcana Linux's own counterpart to Debian's desktop-base and PikaOS's
# rebuild of it: one data-only package that carries the distribution artwork,
# so an installed system, a repo user and the live ISO all get the same files
# from apt instead of from a post-install script.
#
#   v2/local/arcana-desktop-base/build.sh [--out DIR] [--version X]
#
# Default output: v2/repo/pool/main, which is the pool repo-index.sh and the ISO
# read. The package is arch: all (artwork and text only), so it builds on any
# host with dpkg-deb -- no builder image and no network needed.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
NAME="arcana-desktop-base"
VERSION="1.0.2"
OUT="$ROOT/v2/repo/pool/main"
STAGE_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --out)     OUT="${2:?--out needs a directory}"; shift 2 ;;
        --version) VERSION="${2:?--version needs a value}"; shift 2 ;;
        --stage-only) STAGE_ONLY=1; shift ;;
        -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

die() { printf '!!! %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

[ -f "$ROOT/wallpapers/late-morning.png" ] || die "wallpapers/late-morning.png is missing"
[ -f "$ROOT/wallpapers/evening.png" ] || die "wallpapers/evening.png is missing"
[ -f "$ROOT/branding/Arcana.png" ] || die "branding/Arcana.png is missing"

STAGE="$(mktemp -d)"
if [ "$STAGE_ONLY" = 1 ]; then
    trap ':' EXIT
else
    trap 'rm -rf "$STAGE"' EXIT
fi
PKG="$STAGE/$NAME"
install -d "$PKG/DEBIAN" "$PKG/usr/share"

# ---------------------------------------------------------------------------
# 1. logo
# ---------------------------------------------------------------------------
log "staging the logo"
install -Dm0644 "$ROOT/branding/Arcana.png" "$PKG/usr/share/pixmaps/arcana-logo.png"
install -Dm0644 "$ROOT/branding/Arcana.png" \
    "$PKG/usr/share/icons/hicolor/256x256/apps/arcana-logo.png"

# ---------------------------------------------------------------------------
# 2. wallpapers: plain files, day/night XMLs and one Plasma wallpaper package
#    per image, which is the layout Debian's desktop-base uses.
# ---------------------------------------------------------------------------
log "staging the wallpapers"
BG="$PKG/usr/share/backgrounds/Arcana"
# One Plasma wallpaper package per image, all named /usr/share/wallpapers/
# Arcana-<slug>. WP is the prefix so the path stays readable below.
WP="$PKG/usr/share/wallpapers/Arcana"
install -d "$BG" "$PKG/usr/share/wallpapers"

for img in "$ROOT"/wallpapers/*.jpg "$ROOT"/wallpapers/*.jpeg \
           "$ROOT"/wallpapers/*.webp "$ROOT"/wallpapers/*.png; do
    [ -f "$img" ] || continue
    install -m0644 "$img" "$BG/$(basename "$img")"
done

# Plasma 6 day/night pairs name /usr/share/backgrounds/floatfin upstream; point
# them at where the images are installed here.
if [ -d "$ROOT/wallpapers/dynamic" ]; then
    install -d "$BG/dynamic"
    for xml in "$ROOT"/wallpapers/dynamic/*.xml; do
        [ -f "$xml" ] || continue
        sed 's#/usr/share/backgrounds/floatfin/#/usr/share/backgrounds/Arcana/#g' \
            "$xml" > "$BG/dynamic/$(basename "$xml")"
    done
fi

for img in "$BG"/*.jpg "$BG"/*.jpeg "$BG"/*.webp "$BG"/*.png; do
    [ -f "$img" ] || continue
    base="$(basename "$img")"
    stem="${base%.*}"
    slug="$(printf '%s' "$stem" | tr '[:upper:] ' '[:lower:]-')"
    label="$(printf '%s' "$stem" | tr '-' ' ')"
    dir="$WP-$slug"
    install -d "$dir/contents/images"
    install -m0644 "$img" "$dir/contents/images/$base"
    cat > "$dir/metadata.json" <<JSON
{
    "KPlugin": {
        "Id": "Arcana-$slug",
        "Name": "Arcana Linux: $label",
        "License": "unknown"
    }
}
JSON
done

# The default wallpaper: Adventure Time by day, Adventure Time sunrise at
# night. Both folders must hold the same file name.
DAY="$BG/adventure-time-daytime.jpg"
NIGHT="$BG/adventure-time-sunrise.jpg"
PAIR="$WP-adventure-time"
install -d "$PAIR/contents/images" "$PAIR/contents/images_dark"
install -m0644 "$DAY" "$PAIR/contents/images/adventure-time.jpg"
install -m0644 "$NIGHT" "$PAIR/contents/images_dark/adventure-time.jpg"
cat > "$PAIR/metadata.json" <<'JSON'
{
    "KPackageStructure": "Plasma/Wallpaper",
    "KPlugin": {
        "Id": "Arcana-adventure-time",
        "Name": "Arcana Linux: Adventure Time",
        "Description": "Adventure Time by day, sunrise at night",
        "Version": "1.0",
        "ServiceTypes": ["Plasma/Wallpaper"]
    },
    "X-Plasma-API-Minimum-Version": "6.0"
}
JSON

# ---------------------------------------------------------------------------
# 3. plymouth splash
# ---------------------------------------------------------------------------
log "staging the plymouth theme"
PLY="$PKG/usr/share/plymouth/themes/arcana"
install -d "$PLY"
install -m0644 "$ROOT/iso-v2/config/arcana/plymouth/arcana.plymouth" "$PLY/"
install -m0644 "$ROOT/iso-v2/config/arcana/plymouth/arcana.script" "$PLY/"
install -m0644 "$ROOT/branding/Arcana.png" "$PLY/logo.png"

# ---------------------------------------------------------------------------
# 4. KDE: colour scheme, look-and-feel, kdeglobals
# ---------------------------------------------------------------------------
log "staging the KDE defaults"
install -Dm0644 "$ROOT/iso-v2/config/arcana/Arcana.colors" \
    "$PKG/usr/share/color-schemes/Arcana.colors"
install -d "$PKG/usr/share/plasma/look-and-feel"
cp -a "$ROOT/iso-v2/config/arcana/look-and-feel/org.arcana.desktop" \
    "$PKG/usr/share/plasma/look-and-feel/"
install -Dm0644 "$ROOT/iso-v2/config/arcana/kdeglobals" "$PKG/etc/xdg/kdeglobals"

# ---------------------------------------------------------------------------
# 5. fastfetch: the Arcana Linux banner
# ---------------------------------------------------------------------------
log "staging the fastfetch configuration"
FF="$ROOT/iso-v2/config/arcana/fastfetch"
install -Dm0644 "$FF/logo.txt" "$PKG/usr/share/arcana/fastfetch/logo.txt"
install -Dm0644 "$FF/config.jsonc" "$PKG/etc/fastfetch/config.jsonc"
install -Dm0644 "$FF/config.jsonc" "$PKG/etc/xdg/fastfetch/config.jsonc"

# ---------------------------------------------------------------------------
# 6. package metadata
# ---------------------------------------------------------------------------
log "writing the package metadata"
install -Dm0644 "$ROOT/LICENSE" "$PKG/usr/share/doc/$NAME/copyright"
if [ -f "$ROOT/LICENSE.GPL-3" ]; then
    install -Dm0644 "$ROOT/LICENSE.GPL-3" "$PKG/usr/share/doc/$NAME/LICENSE.GPL-3"
fi

# A conffile must be listed, or dpkg treats the administrator's edits to
# kdeglobals as a local change it may overwrite.
printf '%s\n' /etc/xdg/kdeglobals /etc/fastfetch/config.jsonc \
    /etc/xdg/fastfetch/config.jsonc > "$PKG/DEBIAN/conffiles"

INSTALLED_SIZE="$(du -sk --exclude=DEBIAN "$PKG" | cut -f1)"
cat > "$PKG/DEBIAN/control" <<EOF
Package: $NAME
Version: $VERSION
Architecture: all
Maintainer: Arcana Linux <support@arcana.invalid>
Installed-Size: $INSTALLED_SIZE
Section: x11
Priority: optional
Recommends: desktop-base, plymouth, fastfetch
Description: Arcana Linux desktop artwork, wallpapers and branding
 Ships the Arcana Linux artwork as a package instead of as post-install files:
 the logo, the Plasma colour scheme and look-and-feel, the day/night
 wallpaper set, one Plasma wallpaper package per image, the Plymouth
 boot splash and the fastfetch banner.
 .
 It is the Arcana Linux counterpart to Debian's desktop-base. Debian's own
 desktop-base is not replaced, so its themes stay selectable.
EOF

# --stage-only stops here: it is the way to check what the package would hold on
# a host without dpkg-deb, and it prints the staged tree for inspection.
if [ "$STAGE_ONLY" = 1 ]; then
    log "staged $PKG (dpkg-deb not called)"
    printf '%s\n' "$PKG"
    exit 0
fi

command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb is not installed (use --stage-only to inspect the tree)"
mkdir -p "$OUT"
DEB="$OUT/${NAME}_${VERSION}_all.deb"
rm -f "$DEB"
log "dpkg-deb -> $DEB"
dpkg-deb --build --root-owner-group "$PKG" "$DEB" >/dev/null
dpkg-deb --info "$DEB" >/dev/null || die "the built deb is not readable"

log "built $DEB ($(du -h "$DEB" | cut -f1), installed size ${INSTALLED_SIZE} KiB)"
printf '%s\n' "$DEB"
