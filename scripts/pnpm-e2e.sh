#!/usr/bin/env bash
# Run pnpm inside e2e/, falling back to Node Corepack in non-interactive shells
# and avoiding network/reinstall side effects when running local scripts.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}/e2e"

export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
export npm_config_manage_package_manager_versions=false

extra_flags=()
if [[ "${1:-}" == "run" || "${1:-}" == "exec" ]]; then
    extra_flags+=("--config.verify-deps-before-run=false")
fi

if command -v pnpm >/dev/null 2>&1; then
    exec pnpm ${extra_flags[@]+"${extra_flags[@]}"} "$@"
elif command -v corepack >/dev/null 2>&1; then
    exec corepack pnpm ${extra_flags[@]+"${extra_flags[@]}"} "$@"
else
    echo "❌ Neither 'pnpm' nor 'corepack' was found on PATH." >&2
    exit 127
fi
