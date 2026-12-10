# ClickHouse — Tignis / Cohu fork

A long-lived fork of [ClickHouse](https://github.com/ClickHouse/ClickHouse) that adds
**JWT / bearer-token authentication**. It is maintained so the feature stays a small,
clearly reviewable change on top of current upstream, and so we can keep rebuilding our own
server image as upstream moves.

> This page is `.github/README.md`, which GitHub shows in preference to the upstream root
> `README.md`. The upstream `README.md` is intentionally left untouched, so it never
> conflicts when we sync with upstream.

## What the fork adds

JWT / bearer-token authentication over both the HTTP and native TCP interfaces, validated
against a configured identity provider's JWKS (static file or discovery URL). A verified
token provisions a `jwt:<processor>:<sub>` user with mapped roles. The whole change is a
single commit on `feature/jwt-auth`; configuration is documented under
`docs/concepts/features/security/external-authenticators/jwt.mdx`.

View the complete set of changes (patch + infra) here https://github.com/tignis/ClickHouse/compare/master...tignis:ClickHouse:fork-main

See https://github.com/ClickHouse/ClickHouse/pull/140370 for more details.

## Branch model

| Branch | What it is | Invariant |
| --- | --- | --- |
| `master` | Mirror of `upstream/master`; carries no fork files. | Fast-forward only |
| `feature/jwt-auth` | `master` + **exactly one commit** (the feature). The branch we open the upstream PR from. | Always 1 commit above `master` |
| `fork-main` | `feature/jwt-auth` + one fork-only infra commit (this README, CI, Docker, sync script). The default branch; what we build and deploy. | Infra adds only new paths |
| `fork-rr-cache` | Orphan branch holding the `git rerere` resolutions (the `.git/rr-cache` tree). Sync loads it before a rebase to replay past conflict fixes; a human pushes to it after resolving one by hand. | Orphan; resolutions only, never built or deployed |

The one-commit rule is the point of the fork: anyone can run
`git diff master...feature/jwt-auth` and confirm the fork is upstream plus a single,
self-contained change — nothing else hidden in the tree.

## Keeping up with upstream

`scripts/sync-fork.sh` replays the one feature commit onto the latest upstream `master` and
reassembles `fork-main`:

```bash
./scripts/sync-fork.sh          # dry run: fetch upstream, replay, reassemble (no push)
./scripts/sync-fork.sh --push   # also publish master, feature/jwt-auth, fork-main
```

`.github/workflows/fork-sync.yml` runs this on a schedule. It is **fail-closed**: if the
feature commit does not rebase cleanly onto new upstream, it pushes nothing and opens a
tracking issue for a human to resolve the rebase locally. `git rerere` records that
resolution on the `fork-rr-cache` branch, which the sync loads before each rebase to replay
it. It never guesses a merge.

## Building

`.github/workflows/fork-build.yml` cross-compiles `clickhouse` for x86_64 and aarch64 in
the official `clickhouse/binary-builder` image, assembles a single multi-arch server image,
smoke-tests it (full JWT flow on amd64, boot check on arm64 under QEMU), and pushes it to
GHCR tagged by commit SHA **only if the smoke passes** (`docker/fork/`).

## Releases

A release is the same replay onto a pinned upstream base instead of `master`:
`scripts/sync-fork.sh <upstream_ref> <target_ref>` rebases the fork onto `<upstream_ref>`
and publishes the `<target_ref>` branch. Name it `v<version>-jwt.N` and Fork Build tags the
image with that version (`ghcr.io/…/clickhouse-server:26.11.1.6-jwt.1`).

```bash
./scripts/sync-fork.sh v26.11.1.6-stable v26.11.1.6-jwt.1 --push   # cut + push + build
```

Releases are dispatch-driven: run **Fork Sync** with an `upstream_ref` input (and a
matching `target_ref`) to cut one. The cut pushes the branch and dispatches Fork Build, so
each release gets the same cross-compiled, smoke-tested multi-arch image. The home branches
(`master`, `feature/jwt-auth`, `fork-main`) are left untouched.

## Why a maintained branch instead of a patch file

A `.patch` / `git am` workflow loses history, has no three-way merge, and can't use
`rerere`. Keeping the feature as one real commit on a branch makes every sync an ordinary
rebase: clean when upstream doesn't touch the same lines, and a normal, `rerere`-remembered
conflict resolution when it does.
