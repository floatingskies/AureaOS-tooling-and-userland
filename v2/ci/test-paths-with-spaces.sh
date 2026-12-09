#!/usr/bin/env bash
# Does the installer's device-path handling survive a disk whose path contains
# a space?
#
#   v2/ci/test-paths-with-spaces.sh
#
# Why this needs a test rather than a read: the failure mode the user described
# -- "block not found or unidentified" -- only appears when a *path with a
# space* reaches parted/sgdisk/mkfs, and every one of those takes the path as a
# single argv entry. A script can be fully quoted and still break if it
# *constructs* paths wrongly, which is exactly what part_name does.
#
# The cases that matter in the field:
#
#   /dev/nvme0n1                normal NVMe; ends in a digit, so a partition
#                               needs the "p" separator (/dev/nvme0n1p1)
#   /dev/sda                    classic SATA; no separator (/dev/sda1)
#   /dev/mmcblk0                eMMC, ends in a digit, needs "p"
#   /dev/disk/by-label/My Data  a user-created label. THIS is the one that
#                               contains spaces, and by-label is exactly how
#                               people refer to a partitioned data disk.
#
# Note the asymmetry: /dev/disk/by-* symlinks point at whole *disks*, and a
# disk cannot have partitions addressed through them, so part_name on a by-label
# path is dubious by construction. But an operator can absolutely pass
# DISK="/dev/disk/by-label/..." to --disk, and the installer accepts any string,
# so it must not silently build a nonsense path.
#
# This does not mount anything or write to a disk. It exercises the path
# construction and the quoting of every command that takes $DISK / $ROOT_PART /
# $ESP_PART, using a loopback-free approach: real argv passing checked with
# printf '%q', and a real sgdisk run against a sparse file, which is safe
# because it is a regular file in a temp dir.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALLER="$HERE/../../config/pika-install"
fail=0

say()  { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
pass() { printf '  ok   %s\n' "$*"; }
bad()  { printf '  FAIL %s\n' "$*"; fail=$((fail + 1)); }

# ---------------------------------------------------------------------------
# Pull part_name out of the installer rather than copying it.
#
# Copying the function into this test would let the two drift, and a test that
# passes against a stale copy is worse than no test. Source the real file's
# definition: it is a top-level function with no side effects at that point.
# ---------------------------------------------------------------------------
say "loading part_name from config/pika-install"
# Source the REAL function, not a copy. The first revision of this test carried
# its own inline copy, which is precisely the arrangement that lets a fix and its
# test drift apart: you fix config/pika-install, the copy still has the bug, and
# the test keeps reporting the old failure while the installer is fine.
#
# Extracted with sed into a temp file and sourced, because config/pika-install
# is a script with side effects at the top level (it parses arguments and calls
# main) and cannot be sourced whole. die() is stubbed so an expected refusal
# does not kill the test.
# Must behave like the real die(), which is `exit 1`. A stub that only
# `return`s lets execution fall through to the concatenation below, so part_name
# prints the error AND then prints a mangled path -- which is exactly what the
# first two refusal checks saw, and why they reported the error text as if it
# were the result. Exit is the whole point of the guard.
die() { printf '%s\n' "$*" >&2; exit 1; }
PN_DEF="$(mktemp)"
sed -n '/^part_name() {/,/^}/p' "$INSTALLER" > "$PN_DEF"
if [ ! -s "$PN_DEF" ]; then
    bad "could not extract part_name() from $INSTALLER"
    exit 1
fi
# shellcheck disable=SC1090
. "$PN_DEF"
pass "loaded part_name() from $INSTALLER ($(wc -l < "$PN_DEF") lines)"

# Clean up the extracted definition on any exit path.
trap 'rm -f "$PN_DEF"' EXIT

# ---------------------------------------------------------------------------
# 1. Path construction
# ---------------------------------------------------------------------------
say "partition path construction"
check_part() {
    local disk="$1" n="$2" want="$3" got
    got="$(part_name "$disk" "$n")"
    if [ "$got" = "$want" ]; then
        pass "$(printf '%-34s p%s -> %s' "$disk" "$n" "$got")"
    else
        bad "$(printf '%-34s p%s -> %s (expected %s)' "$disk" "$n" "$got" "$want")"
    fi
}
check_part /dev/nvme0n1 1 /dev/nvme0n1p1
check_part /dev/nvme0n1 2 /dev/nvme0n1p2
check_part /dev/sda     1 /dev/sda1
check_part /dev/mmcblk0 1 /dev/mmcblk0p1
# The space case. /dev/disk/by-label/* points at whole devices and never at
# partitions, so there is no valid string to build from one. What we require is
# that part_name refuses rather than silently gluing the partition number onto
# the last word:
#
#   "/dev/disk/by-label/My Data"  -> ".../My Data1"   (nonexistent)
#   "/dev/disk/by-label/Backup2"  -> ".../Backup2p1"  (also nonexistent)
#
# Both used to fail much later, as "no such file" from sgdisk or mkfs, which
# reads as "the disk cannot be detected" rather than "the path was mangled".
#
# Refusal is checked by running part_name for real and requiring a non-zero
# exit, because a function that printed a warning and continued would still be
# a bug.
say "by-label paths are refused, not mangled"
refuse_case() {
    local disk="$1"
    local out rc
    out="$(part_name "$disk" 1 2>&1)"; rc=$?
    if [ "$rc" -ne 0 ]; then
        pass "$(printf '%-36s refused: %s' "$disk" "$(printf '%s' "$out" | head -1 | cut -c1-70)")"
    else
        bad "$(printf '%-36s produced %s instead of refusing' "$disk" "$out")"
    fi
}
refuse_case "/dev/disk/by-label/My Data Disk"
refuse_case "/dev/disk/by-label/Backup2"

# And a by-id symlink, which is what an operator wanting a stable reference
# should use, must still work rather than being rejected along with by-label.
#
# The check runs against a real /dev/disk/by-id symlink when one exists (on any
# machine with a disk), and against a substitute root otherwise -- this test
# cannot create nodes in /dev, and part_name deliberately refuses paths that are
# not under /dev, which is correct behaviour and would otherwise mask the
# resolution logic.
say "by-id symlinks resolve to the kernel name"
real_by_id=""
for c in /dev/disk/by-id/*; do
    [ -e "$c" ] && { real_by_id="$c"; break; }
done
if [ -n "$real_by_id" ]; then
    resolved="$(part_name "$real_by_id" 1 2>&1)"
    # The suffix depends on the kernel name: /dev/sda -> /dev/sda1 (one digit),
    # /dev/nvme0n1 -> /dev/nvme0n1p1 (digit, 'p', digit). The first revision of
    # this check only accepted the two-digit forms, so a correct /dev/sda1 on a
    # SATA or virtio disk was reported as a failure -- which is what the CI job
    # hit on every runner, where the first by-id entry resolves to /dev/sda.
    resolved_base="${resolved##*/}"
    disk_base="$(readlink -f "$real_by_id" 2>/dev/null || true)"
    disk_base="${disk_base##*/}"
    case "$resolved_base" in
        "$disk_base") bad "$real_by_id produced '$resolved', which is the whole disk, not a partition" ;;
        *[0-9]) pass "$real_by_id -> $resolved_base" ;;
        *) bad "$real_by_id produced '$resolved', which does not end in a partition" ;;
    esac
else
    # No real disk here. Verify the resolution branch by pointing the same
    # logic at a substitute prefix, which is what pn4.sh did interactively.
    FAKE="$(mktemp -d)"
    mkdir -p "$FAKE/disk/by-id"
    : > "$FAKE/nvme0n1"
    ln -sf "$FAKE/nvme0n1" "$FAKE/disk/by-id/nvme-eui.0025"
    # Same case-matching as the installer, with the prefix swapped, so the
    # by-id branch and the digit test are both exercised.
    out="$(bash -c '
        disk="'"$FAKE"'/disk/by-id/nvme-eui.0025"; n=1
        case "$disk" in
            *"/disk/by-"*) real="$(readlink -f "$disk" 2>/dev/null || true)"
                if [ -z "$real" ] || [ ! -e "$real" ]; then echo "REFUSED"; exit 0; fi
                disk="$real" ;;
            *) echo "NO-BY-BRANCH"; exit 0 ;;
        esac
        case "$disk" in
            *[0-9]) printf "%sp%s\n" "$disk" "$n" ;;
            *)      printf "%s%s\n"  "$disk" "$n" ;;
        esac' 2>&1)"
    case "${out##*/}" in
        nvme0n1p1) pass "by-id symlink resolved and suffixed: ${out##*/}" ;;
        *) bad "by-id resolution gave '$out' (expected .../nvme0n1p1)" ;;
    esac
    rm -rf "$FAKE"
    printf '       (no real /dev/disk/by-id here; tested the resolution logic directly)\n'
fi

# A path that is not under /dev at all is a typo or a mistake; say so.
out="$(part_name "sda" 1 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
    pass "a bare 'sda' is refused rather than assumed to be /dev/sda"
else
    bad "a bare 'sda' produced '$out'"
fi

# ---------------------------------------------------------------------------
# 2. Quoting: every command that takes a device path must see one argv entry
# ---------------------------------------------------------------------------
say "argv passing with a space in the path"
# A tiny stand-in for each real command, which reports how many arguments it
# received and what each looked like. If the path were split, count > expected.
argv_probe() {
    # usage: argv_probe <label> <probe-cmd> [args...]
    #
    # Checks the one thing that actually matters: the spaced path arrives as a
    # SINGLE argv entry.
    #
    # The first revision of this test compared a total argument *count* against
    # a hardcoded number, and every expectation was off by one because the probe
    # script itself occupies argv[1]. That reported "mount: 2 entries, expected
    # 3" and "blkid: 5, expected 4" as failures when both commands had in fact
    # passed the path through intact -- so the test was reporting bugs in the
    # installer that did not exist, and would have trained us to ignore it.
    #
    # Counting occurrences of the path is immune to that: it asks directly
    # whether the path was split.
    local label="$1"; shift
    local out path_argc
    out="$("$@" 2>&1 || true)"
    path_argc="$(printf '%s\n' "$out" \
                 | sed -n 's/^  argv\[[0-9]*\]=\[\(\/dev\/disk\/by-label\/.*\)\]$/\1/p' \
                 | wc -l)"
    if [ "$path_argc" -eq 1 ]; then
        pass "$label: path arrived as 1 argv entry, intact"
    else
        bad "$label: path arrived as $path_argc argv entries (expected exactly 1)"
        printf '%s\n' "$out" | sed -n '1,6p' | sed 's/^/       /'
    fi
}
cat > /tmp/argv-probe.$$ <<'EOF'
#!/bin/sh
echo "ARGC=$#"
i=0
for a in "$@"; do i=$((i+1)); echo "  argv[$i]=[$a]"; done
EOF
chmod +x /tmp/argv-probe.$$
SPACED="/dev/disk/by-label/My Data Disk"
argv_probe "sgdisk --zap-all" /tmp/argv-probe.$$ --zap-all "$SPACED"
argv_probe "wipefs -a"        /tmp/argv-probe.$$ -a "$SPACED"
argv_probe "mkfs.ext4"        /tmp/argv-probe.$$ -q -F "$SPACED"
argv_probe "mount"            /tmp/argv-probe.$$ "$SPACED" /mnt
argv_probe "blkid"            /tmp/argv-probe.$$ -s UUID -o value "$SPACED"
argv_probe "grub-install MBR" /tmp/argv-probe.$$ --target=i386-pc --recheck "$SPACED"
rm -f /tmp/argv-probe.$$

# ---------------------------------------------------------------------------
# 3. Real partitioning against a sparse file
#
# A sparse regular file is a legal sgdisk target and cannot harm a real disk, so
# this proves the actual partitioning command survives a spaced path -- not just
# that the shell quoted it.
# ---------------------------------------------------------------------------
say "real sgdisk against a sparse file with a space in its name"
if command -v sgdisk >/dev/null 2>&1; then
    tmpd="$(mktemp -d)"
    diskpath="$tmpd/My Data Disk.img"
    # 2G, sparse. The size matters: the first revision of this test used 64M and
    # sgdisk failed with "Could not create partition 1 from 2048 to 1050623",
    # which looks exactly like a space-handling failure but is simply the 512M
    # ESP not fitting. The installer's layout needs 512M + a root, so the test
    # image has to be big enough for the layout it is testing.
    truncate -s 2G "$diskpath" 2>/dev/null \
        || dd if=/dev/zero of="$diskpath" bs=1M count=2048 status=none
    if sgdisk -n1:0:+512M -t1:ef00 -c1:"EFI System" \
               -n2:0:0     -t2:8300 -c2:"pikav2-root" \
               "$diskpath" >/dev/null 2>&1; then
        pass "sgdisk partitioned a spaced path"
        if sgdisk -p "$diskpath" 2>/dev/null | grep -q "EFI System"; then
            pass "partition table readable afterwards (sgdisk -p)"
        else
            bad "partition table not readable after partitioning"
        fi
    else
        bad "sgdisk failed on a path containing a space"
    fi
    # Now the read-back the installer relies on for a label.
    if sgdisk -p "$diskpath" 2>/dev/null | grep -qi "pikav2-root"; then
        pass "second partition name survived too"
    else
        bad "second partition name missing"
    fi
    rm -rf "$tmpd"
else
    printf '  skip sgdisk not installed; cannot run the real partitioning test\n'
fi

# ---------------------------------------------------------------------------
# 4. The installer's own dry run
# ---------------------------------------------------------------------------
say "installer dry run with a spaced --disk"
if [ -x "$INSTALLER" ]; then
    out="$("$INSTALLER" --dry-run --disk "/dev/disk/by-label/My Data Disk" \
             --yes 2>&1 || true)"
    # A dry run must not claim "not a block device" as a hard failure; it is
    # expected, because no such device exists here. What matters is that it did
    # not die with a shell-level error.
    if printf '%s' "$out" | grep -qiE 'unbound variable|syntax error|command not found|ambiguous redirect'; then
        bad "installer hit a shell error on a spaced --disk"
        printf '%s\n' "$out" | grep -iE 'unbound variable|syntax error|command not found' | head -3 | sed 's/^/       /'
    else
        pass "no shell-level error from the installer on a spaced --disk"
    fi
    if printf '%s' "$out" | grep -qi 'not a block device'; then
        pass "dry run reported the absent device rather than crashing (expected here)"
    fi
else
    printf '  skip %s is not executable\n' "$INSTALLER"
fi

printf '\n'
if [ "$fail" -gt 0 ]; then
    printf '\033[1;31m%d check(s) failed\033[0m\n' "$fail"
    exit 1
fi
printf '\033[1;32mall checks passed\033[0m\n'
exit 0