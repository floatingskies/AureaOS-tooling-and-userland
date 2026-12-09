#!/usr/bin/env bash
# Print the id of the most recent successful run of <workflow> that uploaded an
# artifact whose name starts with <prefix>.
#
#   v2/ci/latest-artifact-run.sh --workflow v2-packages.yml --artifact v2-debs-
#   v2/ci/latest-artifact-run.sh --workflow repo-index.yml  --artifact v2-repo
#
# Why this exists: a run can succeed and upload nothing. A push-triggered
# "v2 package builds" run whose packages were all already built and cached does
# exactly that, and a manual dispatch of repo-index / iso / repo-publish has no
# artifacts of its own at all. Both cases used to hand an empty pool to the next
# step, which then failed with "no debs" or "artifact not found" -- a failure
# that reads like a broken build but is really "nothing was published".
#
# Requires GH_TOKEN (or an authenticated gh). Prints the run id on stdout and
# exits 0; prints a reason on stderr and exits 1 when no run qualifies.
set -euo pipefail

REPO="${GITHUB_REPOSITORY:-}"
WORKFLOW=""
ARTIFACT=""
LIMIT=100

usage() {
    echo "usage: $0 [--workflow <file>] --artifact <name-prefix> [--repo owner/name] [--limit N]" >&2
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --repo)     REPO="${2:-}"; shift 2 ;;
        --workflow) WORKFLOW="${2:-}"; shift 2 ;;
        --artifact) ARTIFACT="${2:-}"; shift 2 ;;
        --limit)    LIMIT="${2:-}"; shift 2 ;;
        -h|--help)  usage ;;
        *) echo "unknown argument: $1" >&2; usage ;;
    esac
done

[ -n "$REPO" ]     || { echo "no repository; set GITHUB_REPOSITORY or pass --repo" >&2; exit 2; }
[ -n "$ARTIFACT" ] || { echo "--artifact is required" >&2; exit 2; }

# --workflow narrows the search to one workflow. Without it, every workflow is
# searched: the pipeline uploads v2-repo from a job inside its own run, and a
# manual ISO dispatch that only looked at repo-index.yml runs picked a stale
# index from before the packages were rebuilt.
WF_ARGS=()
[ -n "$WORKFLOW" ] && WF_ARGS=(--workflow "$WORKFLOW")

# The prefix is a plain artifact name (letters, digits, '-' and '_'), so it can
# be anchored in a basic regex without escaping.
while IFS= read -r r; do
    [ -n "$r" ] || continue
    names="$(gh api "repos/$REPO/actions/runs/$r/artifacts" \
               --jq '.artifacts[].name' 2>/dev/null || true)"
    if printf '%s\n' "$names" | grep -q "^${ARTIFACT}"; then
        printf '%s\n' "$r"
        exit 0
    fi
# No --status filter: a run can end red (a later stage failed) and still hold a
# good artifact, and the pipeline's repo job is exactly that case.
done < <(gh run list --repo "$REPO" ${WF_ARGS[@]+"${WF_ARGS[@]}"} \
           --limit "$LIMIT" --json databaseId --jq '.[].databaseId' || true)

echo "no run has an artifact starting with '$ARTIFACT'" >&2
exit 1
