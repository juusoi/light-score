#!/usr/bin/env bash
# Start an ephemeral loopback mock backend + frontend on free ports, wait for
# /health readiness, execute the given command, and always tear down cleanly.
set -euo pipefail

if [[ $# -eq 0 ]]; then
    echo "Usage: $0 <command> [args...]" >&2
    exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON_BIN="${REPO_ROOT}/.venv/bin/python"
if [[ ! -x "${PYTHON_BIN}" ]]; then
    PYTHON_BIN="$(command -v python3)"
fi

if [[ -z "${BACKEND_PORT:-}" || -z "${FRONTEND_PORT:-}" ]]; then
    read -r FREE_BACKEND_PORT FREE_FRONTEND_PORT < <(
        "${PYTHON_BIN}" -c '
import socket
s1 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s1.bind(("127.0.0.1", 0))
s2 = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s2.bind(("127.0.0.1", 0))
print(s1.getsockname()[1], s2.getsockname()[1])
s1.close()
s2.close()
'
    )
    BACKEND_PORT="${BACKEND_PORT:-${FREE_BACKEND_PORT}}"
    FRONTEND_PORT="${FRONTEND_PORT:-${FREE_FRONTEND_PORT}}"
fi

if [[ ! "${BACKEND_PORT}" =~ ^[0-9]+$ ]] || [[ ! "${FRONTEND_PORT}" =~ ^[0-9]+$ ]]; then
    echo "❌ BACKEND_PORT and FRONTEND_PORT must be numeric port values." >&2
    exit 2
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/light-score-mock.XXXXXX")"
BACKEND_LOG="${TMP_DIR}/backend.log"
FRONTEND_LOG="${TMP_DIR}/frontend.log"
BACKEND_PID=""
FRONTEND_PID=""

cleanup() {
    local exit_code=$?
    for pid in "${FRONTEND_PID}" "${BACKEND_PID}"; do
        if [[ -n "${pid}" ]] && kill -0 "${pid}" 2>/dev/null; then
            kill "${pid}" 2>/dev/null || true
            wait "${pid}" 2>/dev/null || true
        fi
    done
    rm -rf "${TMP_DIR}"
    return "${exit_code}"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

MOCK_ESPN=true PYTHONPATH="${REPO_ROOT}/backend/src" \
    "${PYTHON_BIN}" -m uvicorn main:app \
    --host 127.0.0.1 --port "${BACKEND_PORT}" --log-level warning \
    >"${BACKEND_LOG}" 2>&1 &
BACKEND_PID=$!

BACKEND_URL="http://127.0.0.1:${BACKEND_PORT}" \
    "${PYTHON_BIN}" -m flask --app "${REPO_ROOT}/frontend/src/app.py" run \
    --no-reload --no-debugger \
    --host 127.0.0.1 --port "${FRONTEND_PORT}" \
    >"${FRONTEND_LOG}" 2>&1 &
FRONTEND_PID=$!

wait_for_health() {
    local name=$1
    local pid=$2
    local url=$3
    local log_file=$4

    for _ in $(seq 1 60); do
        if ! kill -0 "${pid}" 2>/dev/null; then
            echo "❌ Ephemeral ${name} exited prematurely. Logs:" >&2
            cat "${log_file}" >&2 || true
            return 1
        fi
        if "${PYTHON_BIN}" -c '
import sys, urllib.request
try:
    with urllib.request.urlopen(sys.argv[1], timeout=1) as resp:
        sys.exit(0 if resp.status == 200 else 1)
except Exception:
    sys.exit(1)
' "${url}" 2>/dev/null; then
            return 0
        fi
        sleep 0.25
    done

    echo "❌ Timed out waiting for ephemeral ${name} at ${url}. Logs:" >&2
    cat "${log_file}" >&2 || true
    return 1
}

wait_for_health "backend" "${BACKEND_PID}" "http://127.0.0.1:${BACKEND_PORT}/health" "${BACKEND_LOG}"
wait_for_health "frontend" "${FRONTEND_PID}" "http://127.0.0.1:${FRONTEND_PORT}/health" "${FRONTEND_LOG}"

export MOCK_ESPN="true"
export BACKEND_URL="http://127.0.0.1:${BACKEND_PORT}"
export SERVICE_URL="http://127.0.0.1:${FRONTEND_PORT}"

"$@"
