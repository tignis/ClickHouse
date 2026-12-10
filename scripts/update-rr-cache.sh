#!/usr/bin/env bash
#
# Publish the local git rerere cache (.git/rr-cache) to the fork-rr-cache branch on origin, so
# that sync-fork.sh replays these conflict resolutions on future rebases.
#
#   update-rr-cache.sh [--no-push]
#
# Run it after resolving a sync conflict by hand and letting rerere record the fix:
#
#   git add -A && git rebase --continue    # rerere records the resolution
#   scripts/update-rr-cache.sh             # publish it
#
# fork-rr-cache is a standalone (orphan) branch holding only the .git/rr-cache tree. sync-fork.sh
# loads it read-only before each rebase; this script is its only writer. Existing resolutions on
# the remote branch are merged into the local cache first, so a push never drops another's entry.
#
set -euo pipefail

BRANCH="fork-rr-cache"
PUSH=1
[ "${1:-}" = "--no-push" ] && PUSH=0

cd "$(git rev-parse --show-toplevel)"

[ -d .git/rr-cache ] && [ -n "$(ls -A .git/rr-cache 2>/dev/null)" ] \
    || { echo "no resolutions in .git/rr-cache; nothing to publish." >&2; exit 1; }

# Fold any resolutions already on the remote branch into the local cache; its tip becomes the
# parent so the branch keeps an append-only history.
parent=""
if git fetch --no-tags origin "$BRANCH" >/dev/null 2>&1; then
    git archive FETCH_HEAD | tar -x -C .git/rr-cache
    parent=$(git rev-parse FETCH_HEAD)
fi

# Build a tree from .git/rr-cache with a throwaway index, leaving the real index and worktree
# untouched.
idx="$(git rev-parse --absolute-git-dir)/rr-cache-index.tmp"
rm -f "$idx"
trap 'rm -f "$idx"' EXIT
GIT_INDEX_FILE="$idx" git --work-tree=.git/rr-cache add -A
tree=$(GIT_INDEX_FILE="$idx" git write-tree)

if [ -n "$parent" ] && [ "$tree" = "$(git rev-parse "$parent^{tree}")" ]; then
    echo "$BRANCH already up to date; nothing to publish."
    exit 0
fi

msg="rerere cache: $(ls -1d .git/rr-cache/*/ | wc -l | tr -d ' ') resolution(s) as of $(date +%Y-%m-%d)"
if [ -n "$parent" ]; then
    commit=$(git commit-tree "$tree" -p "$parent" -m "$msg")
else
    commit=$(git commit-tree "$tree" -m "$msg")
fi
git branch -f "$BRANCH" "$commit"
echo "updated $BRANCH -> $(git rev-parse --short "$commit")  ($msg)"

if [ "$PUSH" -eq 1 ]; then
    git push origin "$BRANCH"
    echo "pushed $BRANCH to origin."
else
    echo "local only (--no-push). Publish with: git push origin $BRANCH"
fi
