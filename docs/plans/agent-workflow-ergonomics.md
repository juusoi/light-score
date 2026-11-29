# Agent Workflow Ergonomics & Hooks

Status: **Implemented** (see [`DEC-017`](../decision-log.md))

## Summary of Delivered Improvements

- **First-class `just` recipes for agent/dev inner loops**:
  - `just test-e2e-mock [args]` runs full or single-spec Playwright tests against a self-contained ephemeral free-port mock backend + frontend (`scripts/with-mock-stack.sh`) with non-interactive reporting (`CI=true`) and guaranteed `trap` teardown.
  - `just screenshots [out] [routes]` (`e2e/scripts/capture-screenshots.mjs`) captures full-page desktop (`1280x800`) and mobile (`390x844`) PNGs against mock mode or an explicit `SERVICE_URL`.
- **Deterministic offline unit test suite**:
  - `conftest.py` guards in `backend/src/utest/`, `frontend/src/utest/`, and `functions/src/utest/` reset backend caches and `MOCK_ESPN` state per test and block unmocked outbound HTTP transports so both `just test` and `just test-mock` pass 100% offline.
- **E2E TypeScript / `pnpm` consistency**:
  - Updated `e2e/tsconfig.json` to `"types": ["node"]` (resolving `@playwright/test` directly via module imports under strict `pnpm`), made local URL helpers in `e2e/playwright.config.js` and `e2e/tests/utils/env.ts` port-agnostic, and added Corepack-aware `scripts/pnpm-e2e.sh`.
- **Zero-dependency check-only Git hooks**:
  - Added `.githooks/pre-commit` and `.githooks/pre-push` (installed via `just dev-setup` / `just install-hooks`) enforcing `main`/`master` branch protection, staged secret-file blocking, formatting (`just fmt-check` / `just fmt-check-e2e`), linting, type checking, workflow linting, and unit tests.
- **Canonical documentation**:
  - Updated [`AGENTS.md`](../../AGENTS.md) and [`docs/development.md`](../development.md) with standardized entrypoints.
