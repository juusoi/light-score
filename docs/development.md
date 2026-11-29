# Development

## Setup

```
just dev-setup
source .venv/bin/activate
```

`just dev-setup` also configures `.githooks/` (`pre-commit` and `pre-push` check-only gates) via `git config core.hooksPath .githooks` (re-runnable via `just install-hooks`).

## Run

Backend:

```
uvicorn backend.src.main:app --reload --port 8000
```

Frontend:

```
BACKEND_URL=http://localhost:8000 flask --app frontend/src/app.py run -p 5000
```

### Mock Mode

Run with mock ESPN data for testing without live API:

```bash
MOCK_ESPN=true uvicorn backend.src.main:app --reload --port 8000
```

Or with containers:

```bash
just mock-up
```

Mock fixtures are in `backend/src/fixtures/`:
- `regular_season.json` - Week 15 regular season games
- `postseason_wildcard.json` - Wild Card round
- `postseason_divisional.json` - Divisional round
- `postseason_conference.json` - Conference championships
- `postseason_superbowl.json` - Super Bowl
- `standings.json` - Full 32-team standings
- `playoff_seeds.json` - AFC/NFC seeds with game results

## Tests

```
just test
```

### E2E Tests

Self-contained against an ephemeral free-port mock stack (no running containers required):

```bash
just test-e2e-mock
just test-e2e-mock tests/home.spec.ts
```

Capture desktop + mobile UI screenshots against mock mode:

```bash
just screenshots /tmp/light-score-screenshots / /no-scores
```

Against already-running services (`just up` or `just mock-up`):

```bash
just test-e2e
```

## Lint & Security

```
just lint fmt ty
just security
```

## API Endpoints

| Endpoint | Description |
| -------- | ----------- |
| `/games/weekly` | Weekly games with scores |
| `/games/weekly/context` | Current week/season info |
| `/games/weekly/navigation` | Prev/next week links |
| `/standings` | Cached standings from local file |
| `/standings/live` | Live standings by division |
| `/teams` | Team list with metadata |
| `/playoffs/bracket` | Playoff bracket with seeds and games |
