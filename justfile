# Project configuration
python := ".venv/bin/python"
project := "light-score"

# Container engine: override with `just --set docker docker`
docker := "podman"

# Default recipe: show available commands
default:
    @just --list

# --- Development ---

# Set up development environment (venv + deps + security tools + git hooks)
dev-setup:
    uv venv --allow-existing
    uv sync --dev --all-extras
    @if [ -e ".git" ]; then just install-hooks || echo "⚠️  Skipped git hook config (run 'just install-hooks' manually)"; fi
    @echo "✅ Development environment ready!"
    @echo "💡 Activate with: source .venv/bin/activate"

# Install repository check-only git hooks (.githooks/)
install-hooks:
    chmod +x .githooks/pre-commit .githooks/pre-push
    git config core.hooksPath .githooks
    @echo "✅ Configured git core.hooksPath -> .githooks"

# Sync all dependencies from pyproject.toml
sync:
    uv sync --dev --all-extras

# --- Code Quality (Python) ---

# Run linter (ruff check)
lint:
    {{ python }} -m ruff check .

# Lint GitHub Actions workflows (actionlint)
lint-actions:
    #!/usr/bin/env bash
    set -euo pipefail
    if command -v actionlint >/dev/null 2>&1; then
        actionlint .github/workflows/*.yaml
    else
        {{ docker }} run --rm -v "$(pwd):/repo" -w /repo rhysd/actionlint:latest \
            -color .github/workflows/*.yaml
    fi

# Format code (ruff format)
fmt:
    {{ python }} -m ruff format .

# Check code formatting without modifying files
fmt-check:
    {{ python }} -m ruff format --check .

# Run type checking (ty)
# PYTHONPATH must match CI's type-check step so local results reproduce CI.
ty:
    PYTHONPATH=backend/src:frontend/src:functions/src {{ python }} -m ty check .

# Run all Python tests (backend + frontend + functions)
test:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🏗️  Running backend tests..."
    cd backend/src && {{ justfile_directory() }}/{{ python }} -m pytest utest/ -v
    echo "🌐 Running frontend tests..."
    cd {{ justfile_directory() }}/frontend/src && {{ justfile_directory() }}/{{ python }} -m pytest utest/ -v
    echo "⚡ Running functions tests..."
    cd {{ justfile_directory() }}/functions/src && {{ justfile_directory() }}/{{ python }} -m pytest utest/ -v
    echo "✅ All tests passed!"

# Run full CI pipeline (lint + format check + actions lint + type check + test)
ci: lint fmt-check lint-actions ty test

# --- Security ---

# Run security checks (bandit + pip-audit)
security:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🔍 Running Bandit security scan..."
    {{ python }} -m bandit -c pyproject.toml -r backend/src -x "backend/src/utest" -q
    {{ python }} -m bandit -c pyproject.toml -r frontend/src -x "frontend/src/utest" -q
    {{ python }} -m bandit -c pyproject.toml -r functions/src -x "functions/src/utest" -q
    echo "✅ Bandit scan passed!"
    echo "🔍 Running pip-audit dependency scan..."
    {{ python }} -m pip_audit --desc
    echo "✅ Dependency audit passed!"

# --- E2E Tests (TypeScript) ---

[private]
ensure-e2e-deps:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ ! -d "e2e/node_modules" ]; then
        echo "📦 Installing E2E dependencies..."
        bash scripts/pnpm-e2e.sh install
    fi

# Run E2E linting (ESLint)
lint-e2e: ensure-e2e-deps
    bash scripts/pnpm-e2e.sh run lint

# Format E2E code (Prettier)
fmt-e2e: ensure-e2e-deps
    bash scripts/pnpm-e2e.sh run fmt

# Check E2E formatting without modifying files (Prettier)
fmt-check-e2e: ensure-e2e-deps
    bash scripts/pnpm-e2e.sh run fmt:check

# Run E2E type checking (TypeScript)
ty-e2e: ensure-e2e-deps
    bash scripts/pnpm-e2e.sh run type-check

# Run E2E tests against an already-running stack (Playwright)
test-e2e: ensure-e2e-deps
    SERVICE_URL="${SERVICE_URL:-http://localhost:5000}" bash scripts/pnpm-e2e.sh run test:ci

# Run E2E spec(s) against an ephemeral free-port mock stack (non-interactive)
[positional-arguments]
test-e2e-mock *args: ensure-e2e-deps
    #!/usr/bin/env bash
    set -euo pipefail
    browser_project="chromium"
    if ! (cd e2e && node -e "import('@playwright/test').then(async ({ chromium }) => { const fs = await import('node:fs'); process.exit(fs.existsSync(chromium.executablePath()) ? 0 : 1); })") 2>/dev/null; then
        browser_project="chrome"
    fi
    CI=true bash scripts/with-mock-stack.sh bash scripts/pnpm-e2e.sh exec playwright test --project="${browser_project}" --project=api "$@"

# Capture desktop + mobile PNG screenshots (uses ephemeral mock stack unless SERVICE_URL is set)
[positional-arguments]
screenshots out="/tmp/light-score-screenshots" *routes: ensure-e2e-deps
    #!/usr/bin/env bash
    set -euo pipefail
    out_dir="$1"
    shift
    if [[ -n "${SERVICE_URL:-}" ]]; then
        node e2e/scripts/capture-screenshots.mjs --out "${out_dir}" "$@"
    else
        bash scripts/with-mock-stack.sh node e2e/scripts/capture-screenshots.mjs --out "${out_dir}" "$@"
    fi

# Run E2E CI pipeline (lint + format check + type check + test)
ci-e2e: lint-e2e fmt-check-e2e ty-e2e test-e2e

# --- Mock Mode ---

# Start services with mock ESPN data using containers
mock-up:
    MOCK_ESPN=true {{ docker }} compose up -d
    @echo "✅ Mock services started!"
    @echo "💡 Backend: http://localhost:8000 (fixture data)"
    @echo "💡 Frontend: http://localhost:5000"

# Start services locally without containers using the virtual environment
local-mock-up:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "🚀 Starting mock backend on http://127.0.0.1:8000..."
    MOCK_ESPN=true PYTHONPATH=backend/src {{ python }} -m uvicorn main:app --host 127.0.0.1 --port 8000 &
    BACKEND_PID=$!
    cleanup() {
        kill "${BACKEND_PID}" 2>/dev/null || true
        wait "${BACKEND_PID}" 2>/dev/null || true
    }
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    echo "🚀 Starting frontend on http://127.0.0.1:5000..."
    BACKEND_URL=http://127.0.0.1:8000 {{ python }} -m flask --app frontend/src/app.py run --no-reload --no-debugger --host 127.0.0.1 --port 5000

# Run tests in mock mode
test-mock:
    MOCK_ESPN=true just test

# --- Containers ---

# Build Docker/Podman images
build-images:
    {{ docker }} compose build

# Start services in containers
up:
    {{ docker }} compose up -d
    @echo "✅ Services started!"
    @echo "💡 Backend: http://localhost:8000"
    @echo "💡 Frontend: http://localhost:5000"

# Stop and remove containers
down:
    {{ docker }} compose down -v --remove-orphans

# Show container logs (follow)
logs:
    {{ docker }} compose logs -f --tail=100

# Show container and image status
status:
    {{ docker }} ps --filter "name={{ project }}" --format "table {{{{.Names}}}}\t{{{{.Status}}}}\t{{{{.Ports}}}}"
    @echo ""
    {{ docker }} images --filter "reference=localhost/{{ project }}*" --format "table {{{{.Repository}}}}\t{{{{.Tag}}}}\t{{{{.Size}}}}\t{{{{.CreatedSince}}}}"

# Restart all services
restart: down up

# Check dependency consistency
check-deps:
    bash scripts/check-deps.sh

# Check application health
health:
    #!/usr/bin/env bash
    echo "Backend health:"
    curl -sf http://localhost:8000/health > /dev/null && echo "  ✅ Backend is healthy" || echo "  ❌ Backend is unhealthy"
    echo "Frontend health:"
    curl -sf http://localhost:5000/health > /dev/null && echo "  ✅ Frontend is healthy" || echo "  ❌ Frontend is unhealthy"

# --- Cleanup ---

# Basic cleanup (stopped containers + dangling images)
clean: clean-containers

# Remove stopped containers
clean-containers:
    {{ docker }} container prune -f

# Remove dangling images
clean-images:
    {{ docker }} image prune -f

# Deep cleanup (containers, images, volumes, networks)
clean-all: down
    {{ docker }} container prune -f
    {{ docker }} image prune -a -f
    {{ docker }} volume prune -f
    {{ docker }} network prune -f

# Remove project-specific containers and images
clean-project:
    {{ docker }} ps -a --filter "name={{ project }}" --format "{{{{.ID}}}}" | xargs -r {{ docker }} rm -f 2>/dev/null || true
    {{ docker }} images --filter "reference=localhost/{{ project }}*" --format "{{{{.ID}}}}" | xargs -r {{ docker }} rmi -f 2>/dev/null || true

# Nuclear cleanup — ALL unused Docker objects (requires confirmation)
prune:
    #!/usr/bin/env bash
    read -p "⚠️  Remove ALL unused Docker objects? (y/N): " confirm
    [[ "$confirm" == "y" ]] || exit 1
    {{ docker }} system prune -a -f --volumes
    echo "💥 Nuclear cleanup complete!"
