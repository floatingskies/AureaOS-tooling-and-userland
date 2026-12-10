#!/usr/bin/env bash
# Arcana Linux preflight: the cheap checks that catch the breakage we have
# actually hit. Run it before a push; CI runs the same script.
#
#   v2/ci/preflight.sh
#
# It never builds the ISO and needs no network. It fails on:
#   - a shell script that does not parse
#   - a workflow YAML file that does not parse
#   - a brand string that is not Arcana Linux
#   - a recipe package that the fleet list cannot build
#   - a missing default wallpaper, welcome file or staged artwork
#   - a path with a space where a file name must be
#   - an in-tree build script without strict mode
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
FAIL=0
say() { printf '%s\n' "$*"; }
fail() { printf '  FAIL: %s\n' "$*"; FAIL=1; }
ok() { printf '  ok: %s\n' "$*"; }

say "== shell syntax =="
while IFS= read -r f; do
    bash -n "$f" 2>/dev/null || fail "$f does not parse"
done < <(git ls-files '*.sh' 'config/pika-*' 'iso-v2/config/*.sh' \
             'v2/local/*/build.sh' 'v2/local/*/files/*' 2>/dev/null | sort -u)
ok "shell syntax checked"

say "== strict mode in build scripts =="
for f in v2/*.sh v2/local/*/build.sh; do
    grep -qE '^set -euo pipefail$' "$f" || fail "$f does not use set -euo pipefail"
done
ok "build scripts use set -euo pipefail"

say "== workflow YAML =="
if command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' 2>/dev/null; then
    python3 - <<'PY' || FAIL=1
import glob, sys, yaml
bad = 0
for f in glob.glob(".github/workflows/*.yml"):
    try:
        yaml.safe_load(open(f))
    except Exception as e:
        print(f"  FAIL: {f}: {e}"); bad = 1
sys.exit(bad)
PY
    ok "workflow YAML parses"
elif command -v ruby >/dev/null 2>&1; then
    ruby -ryaml -e 'Dir.glob(".github/workflows/*.yml").each { |f| YAML.load_file(f, aliases: true) }' \
        || fail "a workflow YAML file does not parse"
    ok "workflow YAML parses (ruby)"
else
    say "  skip: neither PyYAML nor ruby is installed"
fi

say "== brand =="
old="$(git grep -n -I -E 'AureaOS|aureaos|AUREAOS' -- ':!v2/ci/preflight.sh' \
    | grep -v 'arcana-linux' || true)"
if [ -n "$old" ]; then
    printf '%s\n' "$old" | sed 's/^/  old brand: /'
    fail "old brand strings remain (the repo slug is the only allowed one)"
else
    ok "no old brand strings"
fi
grep -q 'DISTRO_NAME="Arcana Linux"' iso-v2/config/arcana-port.sh || fail "os-release name"
grep -q 'ISO_DISTNAME="Arcana Linux"' iso-v2/info.sh || fail "ISO name"
grep -q '^export ISO_SLUG="Arcana"$' iso-v2/info.sh || fail "ISO file name slug"
grep -q 'AccentColor=196,49,71' iso-v2/config/arcana/kdeglobals || fail "KDE accent"
git grep -q 'github.io/arcana-linux' -- site/index.html config/pika-install config/pika-target-config \
    || fail "the site or the installer does not use the arcana-linux repository URL"
ok "identity strings"

say "== paths that must not contain a space =="
space="$(git grep -n -E '(wallpapers|backgrounds)/Arcana [A-Za-z0-9._-]+\.(png|jpg|jpeg|webp)' -- ':!*.md' || true)"
if [ -n "$space" ]; then
    printf '%s\n' "$space" | sed 's/^/  /'
    fail "a file path uses the display name"
else
    ok "wallpaper paths use the slug"
fi

say "== recipe and fleet =="
fleet="$(awk '!/^#/ && NF { sub(".*/", "", $0); print }' v2/ci/packages.tsv | sort -u)"
# Every PIKA_PKGS name must come from the fleet list or be a local package.
pika="$(awk '/^export PIKA_PKGS=/,/^"$/' iso-v2/info.sh | tr '\n' ' ' | sed 's/export PIKA_PKGS=//; s/"//g')"
local_pkgs="$(sed -n 's/^NAME="\(.*\)"/\1/p' v2/local/*/build.sh | sort -u)"
for p in $pika; do
    if ! printf '%s\n' "$fleet" | grep -qxF "$p" && ! printf '%s\n' "$local_pkgs" | grep -qxF "$p"; then
        fail "PIKA_PKGS has $p, which the fleet list cannot build"
    fi
done
for p in arcana-desktop-base arcana-welcome; do
    printf '%s\n' "$local_pkgs" | grep -qxF "$p" || fail "$p has no local build script"
    grep -q "$p" iso-v2/info.sh || fail "$p is not in the ISO recipe"
done
ok "recipe packages resolve"

say "== default wallpaper =="
[ -f wallpapers/adventure-time-daytime.jpg ] || fail "wallpapers/adventure-time-daytime.jpg is missing"
[ -f wallpapers/adventure-time-sunrise.jpg ] || fail "wallpapers/adventure-time-sunrise.jpg is missing"
layout=iso-v2/config/arcana/look-and-feel/org.arcana.desktop/contents/layouts/org.kde.plasma.desktop-layout.js
grep -q 'wallpapers/Arcana-adventure-time"' "$layout" || fail "the layout does not use the Adventure Time pair"
grep -q 'DynamicMode", 1' "$layout" || fail "the default wallpaper does not switch by time of day"
grep -q 'PAIR="\$WP-adventure-time"' v2/local/arcana-desktop-base/build.sh || fail "the artwork package does not build the pair"
grep -q 'images_dark' v2/local/arcana-desktop-base/build.sh || fail "the artwork package has no night image"
ok "default wallpaper pair"

say "== welcome =="
for f in v2/local/arcana-welcome/build.sh \
         v2/local/arcana-welcome/files/arcana-welcome \
         v2/local/arcana-welcome/files/arcana-welcome-autostart \
         v2/local/arcana-welcome/files/arcana-welcome.desktop \
         v2/local/arcana-welcome/files/arcana-welcome-autostart.desktop \
         v2/local/arcana-welcome/files/arcana-firstboot \
         v2/local/arcana-welcome/files/arcana-firstboot.service; do
    [ -f "$f" ] || fail "$f is missing"
done
v2/local/arcana-welcome/files/arcana-welcome --check >/dev/null \
    || fail "arcana-welcome --check failed"
grep -q 'flatpak remote-add --system' v2/local/arcana-welcome/files/arcana-firstboot \
    || fail "first boot does not add Flathub"
ok "welcome window and first boot"

say "== artwork staging =="
tmp="$(v2/local/arcana-desktop-base/build.sh --stage-only | tail -1)"
for f in usr/share/backgrounds/Arcana/adventure-time-daytime.jpg \
         usr/share/wallpapers/Arcana-adventure-time/metadata.json \
         usr/share/wallpapers/Arcana-adventure-time/contents/images/adventure-time.jpg \
         usr/share/wallpapers/Arcana-adventure-time/contents/images_dark/adventure-time.jpg \
         usr/share/color-schemes/Arcana.colors \
         usr/share/plymouth/themes/arcana/arcana.plymouth \
         usr/share/arcana/fastfetch/logo.txt; do
    [ -e "$tmp/$f" ] || fail "arcana-desktop-base is missing $f"
done
rm -rf "$tmp"
ok "artwork package stages"

say "== one artwork writer =="
if grep -qE 'install .*(backgrounds/Arcana|wallpapers/Arcana-)' iso-v2/config/arcana-port.sh; then
    fail "arcana-port.sh installs artwork that arcana-desktop-base owns"
fi
ok "arcana-port.sh does not install artwork"

if [ "$FAIL" != 0 ]; then
    say ""
    say "preflight failed"
    exit 1
fi
say ""
say "preflight passed"
