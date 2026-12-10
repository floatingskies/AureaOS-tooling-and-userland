#!/usr/bin/env bash
# Build every in-tree Arcana Linux package into one pool.
#
#   v2/build-local.sh [--out DIR]
#
# v2/ci/packages.tsv names the packages that are rebuilt from git.pika-os.com.
# The packages in v2/local/ are ours: they have no upstream repo to clone, so
# they get their own small builder. Everything they produce lands in the same
# pool as the fleet debs, so v2/ci/repo-index.sh and the ISO pick them up with
# no extra wiring.
#
# Adding a package: create v2/local/<name>/build.sh that accepts --out DIR and
# prints the path of the deb it built. Nothing else needs to change.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
OUT="$ROOT/v2/repo/pool/main"

while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUT="${2:?--out needs a directory}"; shift 2 ;;
        -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

mkdir -p "$OUT"
shopt -s nullglob
builders=("$HERE"/local/*/build.sh)
[ "${#builders[@]}" -gt 0 ] || { echo "no builders in $HERE/local" >&2; exit 1; }

failed=0
for b in "${builders[@]}"; do
    name="$(basename "$(dirname "$b")")"
    printf '\n==> building %s\n' "$name"
    if ! "$b" --out "$OUT"; then
        echo "!!! $name failed" >&2
        failed=$((failed + 1))
    fi
done

echo
echo "debs in $OUT: $(find "$OUT" -maxdepth 1 -name '*.deb' | wc -l)"
[ "$failed" -eq 0 ] || { echo "$failed in-tree package(s) failed" >&2; exit 1; }
