#!/usr/bin/env bash
# Boot the fork image, run the isolated JWT smoke test against it, then tear down.
#   FORK_IMAGE=ghcr.io/tignis/clickhouse-server:<commit-sha> bash run.sh
# Requires docker (with compose) and `pip install pyjwt cryptography`.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

export FORK_IMAGE="${FORK_IMAGE:-clickhouse-server:fork-local}"

cleanup() {
    local rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "Smoke failed (exit $rc); server container state and logs:"
        docker compose ps -a || true
        docker compose logs --no-color || true
    fi
    docker compose down -v >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "Starting ${FORK_IMAGE} ..."
docker compose up -d
python3 smoke.py
