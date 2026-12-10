#!/usr/bin/env bash
#
# Keep this fork in sync with upstream ClickHouse, and cut releases -- one operation.
#
# Branch model:
#   master            mirror of upstream/master (fast-forward only; carries no fork files)
#   feature/jwt-auth  master + exactly ONE commit (the JWT feature); rebased each sync
#   fork-main         feature/jwt-auth + ONE infra commit (CI/Docker); reassembled each sync
#
# The script does one thing: replay the fork (the feature commit, then the infra commit on
# top) onto an upstream base, and publish the result to a target branch.
#
#   sync-fork.sh [<upstream_ref> <target_ref>] [--push] [--resolve]
#       Replay onto <upstream_ref> and publish to the <target_ref> branch (e.g.
#       v26.11.1.6-jwt.1). This cuts a release; pushing the branch triggers fork-build,
#       which builds an image tagged with that version. If no upstream or target, default
#       to master and fork-main and push updates.
#
# Fail-closed: any rebase conflict aborts and exits non-zero WITHOUT publishing. Re-run with
# --resolve to leave the conflict in the tree and fix it by hand (rerere records the fix).
#
set -euo pipefail

PUSH=0
RESOLVE=0
POS=()
for a in "$@"; do
    case "$a" in
        --push)    PUSH=1 ;;
        --resolve) RESOLVE=1 ;;
        *)         POS+=("$a") ;;
    esac
done

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/ClickHouse/ClickHouse.git}"
MASTER="master"
FEATURE="feature/jwt-auth"
FORK="fork-main"

note() { printf '\033[1;34m[sync]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[sync] %s\033[0m\n' "$*" >&2; }
fail() {
    printf '\033[1;31m[sync] %s\033[0m\n' "$1" >&2
    [ -n "${GITHUB_OUTPUT:-}" ] && echo "reason=$2" >> "$GITHUB_OUTPUT"
    exit "${3:-1}"
}

git config rerere.enabled true
git config rerere.autoupdate true
git remote get-url upstream >/dev/null 2>&1 || git remote add upstream "$UPSTREAM_URL"

# Load recorded rerere resolutions for the replay (read-only; a human updates fork-rr-cache).
if git fetch --no-tags origin fork-rr-cache >/dev/null 2>&1; then
    mkdir -p .git/rr-cache
    git archive FETCH_HEAD | tar -x -C .git/rr-cache
fi

# Replay the fork onto <base>, fail-closed. Rebases the single feature commit onto <base>,
# then the infra commit(s) on top, on throwaway branches so the real refs never move until
# the caller names them. On success leaves the two rebased commits in these variables, with
# HEAD detached at the buildable one. On conflict returns 2: fail-closed aborts and cleans up,
# or --resolve leaves the rebase in progress on the throwaway branch to fix by hand.
clean_result=""       # <base> + feature            -- publishable as the PR branch
buildable_result=""   # <base> + feature + infra    -- publishable as a deployable ref

end_conflict() {
    [ "$RESOLVE" -eq 1 ] && return 0
    git rebase --abort >/dev/null 2>&1 || true
    git branch -D "$@" >/dev/null 2>&1 || true
}

rebase_with_rerere() {
    local rc=0
    git rebase "$@" >/dev/null 2>&1 || rc=$?
    while [ "$rc" -ne 0 ] && git diff --diff-filter=U --quiet; do
        rc=0
        git -c core.editor=true rebase --continue >/dev/null 2>&1 || rc=$?
    done
    [ "$rc" -eq 0 ]
}

replay_fork_onto() {
    local base="$1"
    local feat_base wf wc
    feat_base=$(git merge-base "$MASTER" "$FEATURE")   # the commit feature sits on
    wf="replay-feat-$$"
    wc="replay-comb-$$"

    git branch -f "$wf" "$FEATURE"
    if ! rebase_with_rerere --onto "$base" "$feat_base" "$wf"; then
        end_conflict "$wf"
        return 2
    fi

    git branch -f "$wc" "$FORK"
    if ! rebase_with_rerere --onto "$wf" "$FEATURE" "$wc"; then
        end_conflict "$wf" "$wc"
        return 2
    fi

    clean_result=$(git rev-parse "$wf")
    buildable_result=$(git rev-parse "$wc")
    git switch --detach "$buildable_result" >/dev/null 2>&1   # leave both temp branches deletable
    git branch -D "$wf" "$wc" >/dev/null 2>&1 || true
    return 0
}

# Resolve the base and target refs. No args => the home line (master -> fork-main). An
# overridden upstream ref must name its own target, so we never point fork-main at a
# non-master replay by accident.
[ "${#POS[@]}" -le 2 ] || fail "usage: sync-fork.sh [<upstream_ref> <target_ref>] [--push] [--resolve]" usage 1
UPSTREAM_REF="${POS[0]:-$MASTER}"
if [ "$UPSTREAM_REF" = "$MASTER" ]; then
    TARGET_REF="${POS[1]:-$FORK}"
else
    { [ "${#POS[@]}" -ge 2 ] && [ -n "${POS[1]}" ]; } \
        || fail "give a target ref: sync-fork.sh <upstream_ref> <target_ref>" usage 1
    TARGET_REF="${POS[1]}"
fi
HOME_SYNC=0
{ [ "$UPSTREAM_REF" = "$MASTER" ] && [ "$TARGET_REF" = "$FORK" ]; } && HOME_SYNC=1

[ -z "$(git status --porcelain)" ] || fail "worktree is dirty; commit or stash first." dirty 1

# Fetch the base.
note "fetching upstream $UPSTREAM_REF"
git fetch --no-tags upstream "$UPSTREAM_REF" >/dev/null 2>&1 \
    || fail "cannot fetch upstream ref '$UPSTREAM_REF'" fetch 1
base=$(git rev-parse FETCH_HEAD)

# Home line only: nothing to do if master hasn't moved and feature already sits on it.
if [ "$HOME_SYNC" -eq 1 ]; then
    if [ "$(git rev-parse "$MASTER")" = "$base" ] && git merge-base --is-ancestor "$base" "$FEATURE"; then
        note "already up to date ($base); nothing to sync."
        exit 0
    fi
    note "home sync: upstream master $(git rev-parse --short "$MASTER") -> $(git rev-parse --short "$base")"
else
    note "cut: $UPSTREAM_REF -> $TARGET_REF"
fi

# Replay (shared), fail-closed.
if ! replay_fork_onto "$base"; then
    if [ "$RESOLVE" -eq 1 ]; then
        fail "CONFLICT left in progress on $(git branch --show-current). Resolve it, then:
    git add -A && git rebase --continue    # rerere records the fix" conflict 2
    fi
    fail "CONFLICT replaying fork onto $UPSTREAM_REF for $TARGET_REF -- re-run with --resolve to fix it locally." conflict 2
fi

# Publish the buildable result to the target branch. The home line additionally advances
# the master mirror and the feature/jwt-auth PR branch and checks the one-commit invariant.
git branch -f "$TARGET_REF" "$buildable_result"
if [ "$HOME_SYNC" -eq 1 ]; then
    git branch -f "$MASTER"  "$base"
    git branch -f "$FEATURE" "$clean_result"
    n=$(git rev-list --count "$MASTER..$FEATURE")
    [ "$n" -eq 1 ] || fail "expected $FEATURE to be exactly 1 commit above master, got $n" invariant 3
    note "feature/jwt-auth = master + 1 commit; fork-main = + infra"
fi
git switch "$TARGET_REF" >/dev/null 2>&1 || true

# Push. Always the target branch; the home line also pushes the master mirror and PR branch.
if [ "$PUSH" -eq 1 ]; then
    git push --force-with-lease origin "$TARGET_REF:$TARGET_REF"
    if [ "$HOME_SYNC" -eq 1 ]; then
        git push origin "$MASTER:$MASTER"
        git push --force-with-lease origin "$FEATURE:$FEATURE"
    fi
    note "pushed."
else
    note "DRY RUN (no --push). Inspect the result, then re-run with --push to publish."
fi
