# Plan: Agent `PreToolUse` Lifecycle Hooks

Status: **proposal / planned follow-up** — not yet implemented.
Related docs: [`agent-workflow-ergonomics.md`](./agent-workflow-ergonomics.md), [`decision-log.md`](../decision-log.md) (`DEC-017`), [`AGENTS.md`](../../AGENTS.md).

---

## 1. Problem & Motivation

`DEC-017` introduced check-only, path-aware Git hooks in `.githooks/` (`pre-commit` and `pre-push`) that enforce branch hygiene, secret-file blocking, formatting, linting, type checking, and unit tests at commit/push time.

However, several failure modes happen **earlier**, during an AI coding agent's tool-execution loop — before `git commit` ever runs:

1. **Secret & credential reads (`AGENTS.md` global §1):** Git hooks only see *staged* files at commit time; they cannot stop an agent from reading `.env`, token-bearing `.npmrc`, or SSH/cloud credentials, or running `printenv` / bare `env` in `run_command`.
2. **Non-interactive YubiKey hangs (`AGENTS.md` global §3):** Hardware-backed SSH/signing keys (`ED25519-SK` with PIN + touch) cannot prompt inside backgrounded agent subshells. If an agent runs `git fetch`, `git pull`, `git commit`, or `git push`, the command hangs waiting for a PIN instead of immediately telling the agent to hand the command to the user.
3. **Editing on `main` before branching (`AGENTS.md` global §2):** Without an edit-time check, an agent that forgets `git branch --show-current` only discovers the mistake after editing files and attempting to commit.
4. **Unapproved destructive or state-changing commands (`AGENTS.md` global §3):** Commands like `git push --force`, `gh pr merge`, `git reset`, `git clean`, or `rm -rf` are safer when gated deterministically before execution rather than relying solely on prompt instructions.

Adding **`PreToolUse` lifecycle hooks** shifts these guardrails left to tool-invocation time, complementing `.githooks/` rather than replacing it:

```
Tool call emitted by agent
        │
        ▼
┌───────────────────────────────────────────────────────────┐
│ PreToolUse Hook (.agents/hooks.json)                      │
│  • Blocks secret reads/edits & env dumps immediately      │
│  • Blocks YubiKey git commands (fetch/pull/commit/push)   │
│  • Blocks workspace edits while HEAD is on main/master    │
│  • Forces confirmation ("force_ask") on destructive ops   │
└───────────────────────────────────────────────────────────┘
        │ (allowed)
        ▼
Workspace edits & local verification (just ci / test-e2e-mock)
        │
        ▼
┌───────────────────────────────────────────────────────────┐
│ Git Hooks (.githooks/pre-commit & pre-push — DEC-017)     │
│  • Verifies formatting, lint, types, workflow & unit tests│
│  • Protects commit/push boundaries for humans & all tools │
└───────────────────────────────────────────────────────────┘
```

---

## 2. Hook Mechanism & Contract

Antigravity discovers project-scoped hooks at `.agents/hooks.json` (and machine-global hooks at `~/.gemini/config/hooks.json`).

For `PreToolUse`, the harness passes a camelCase JSON payload on `stdin`:

```json
{
  "conversationId": "...",
  "workspacePaths": ["/path/to/light-score"],
  "artifactDirectoryPath": "/path/to/artifacts",
  "cwd": "/path/to/light-score",
  "hookEventName": "PreToolUse",
  "stepIdx": 4,
  "toolCall": {
    "id": "toolu_01",
    "name": "run_command",
    "args": {
      "CommandLine": "git fetch"
    }
  }
}
```

And the hook script writes a JSON decision to `stdout`:

```json
{
  "decision": "deny",
  "reason": "git fetch requires interactive YubiKey PIN/touch; ask the user to run it (AGENTS.md §3)."
}
```

Supported `decision` values:
- `"allow"` — proceed normally.
- `"deny"` — hard-block immediately and surface `reason` to the agent.
- `"ask"` — prompt the user for permission (respects cached "Always Allow").
- `"force_ask"` — always prompt the user, ignoring cached permissions.

---

## 3. Proposed `PreToolUse` Guardrails

| Rule | Matched Tools | Trigger Condition | Decision | Reason / Remediation |
| :--- | :--- | :--- | :--- | :--- |
| **1. Secret file access** | `*` (any file/search tool carrying `Path`, `AbsolutePath`, `TargetFile`, or `SearchPath`) | Raw or `realpath`-resolved path matches `.env`, `.env.*` (except `.env.example`/`.env.sample`), `*.pem`, `*.p12`, `*.pfx`, `*.key`, `id_rsa*`, `id_ed25519*`, `*.tfstate*`, `*.tfvars*`, `*kubeconfig*`, `.npmrc`, `.pypirc`, `.netrc`, `.git-credentials`, or `~/.ssh/*`, `~/.aws/*`, `~/.azure/*`, `~/.kube/*`, `~/.config/gh/*`, `~/.config/gcloud/*`, `~/.docker/config.json` | `"deny"` | Secret access is forbidden (`AGENTS.md` §1). |
| **2. Secret / env dump commands** | `run_command` | `CommandLine` invokes bare `env` (without `\| cut -d= -f1`), `printenv`, `export -p`, bare `set`, `/proc/*/environ`, `ps eww`, `docker inspect`, or reads secret files via shell utilities | `"deny"` | Dumping env values or reading secrets via shell is forbidden (`AGENTS.md` §1). |
| **3. YubiKey Git commands** | `run_command` | `CommandLine` runs `git fetch`, `git pull`, `git commit`, or `git push` | `"deny"` | SSH/signing keys require YubiKey PIN/touch; output the exact command for the user to run (`AGENTS.md` §3). |
| **4. Hard-forbidden Git/PR ops** | `run_command` | `CommandLine` runs `git push --force` (not `--force-with-lease`), force-push to `main`/`master`, `gh pr merge`, or `gh pr review --approve` | `"deny"` | Forbidden by `AGENTS.md` §3 ("Never" list). |
| **5. Protected-branch edits** | `write_file`, `edit_file` | Target path resolves inside `workspacePaths` (not under `artifactDirectoryPath`) **and** current Git `HEAD` points to `refs/heads/main` or `refs/heads/master` | `"deny"` | Switch to a feature branch (`git switch -c <type>/<desc>`) before editing repo files (`AGENTS.md` §2). |
| **6. State-changing / destructive commands** | `run_command` | `CommandLine` runs `gh pr create`, `git rebase`, `git merge`, `git reset`, `git restore`, `git checkout --`, `git clean`, `git stash`, `git branch -d/-D`, `git tag`, or `rm -rf` (outside scratch/`/tmp`) | `"force_ask"` | Requires explicit user confirmation (`AGENTS.md` §3). |

---

## 4. Proposed Implementation Design

### 4.1 Zero-Dependency Python Handler

Use a stdlib-only Python 3 module (`scripts/pre_tool_use_hook.py`) invoked via `python3 ../scripts/pre_tool_use_hook.py` from `.agents/hooks.json`:

- **Why Python stdlib over shell + `jq`:** `json`, `pathlib`, `re`, and `shlex` are built into Python 3.13 (already required by the repo), parse arbitrary JSON/quoting safely without command-injection hazards, ignore unknown future payload fields gracefully, and execute in ~15–25 ms.
- **Working-directory & symlink handling:** Per the hooks runtime contract, the hook process CWD is the folder containing `hooks.json` (`.agents/`), *not* the agent's working directory. Relative tool paths must therefore be resolved against payload `cwd`, and both the lexical path and `Path.resolve()` target must be checked so symlinks cannot bypass secret rules.
- **Clean Python imports & type-checking (`DEC-010`):** Placing the evaluator module in `scripts/pre_tool_use_hook.py` (rather than inside dot-prefixed `.agents/`) makes it directly importable from unit tests without `importlib` hacks and keeps `.agents/` limited to declarative JSON config.
- **Sandbox-safe branch check:** Read `<workspace>/.git/HEAD` directly via `pathlib` (handling both standard `.git/HEAD` files and Git worktree `gitdir:` pointers) rather than spawning `git branch --show-current`, which fails inside restricted sandboxes when `~/.config/git/config` is unreadable.

### 4.2 Files to Add / Modify

| File | Change |
| :--- | :--- |
| `.gitignore` & `.dockerignore` | Whitelist `!/.agents/` in `.gitignore` and exclude `.agents/` in `.dockerignore`. |
| `.agents/hooks.json` | Register top-level named hook with `PreToolUse` (`"matcher": "*"`) invoking `python3 ../scripts/pre_tool_use_hook.py` (`timeout: 5`). |
| `scripts/pre_tool_use_hook.py` | Pure rule evaluator `evaluate_pre_tool_use(payload: dict) -> dict` + CLI `stdin`/`stdout` entrypoint. |
| `backend/src/utest/test_pre_tool_use_hook.py` *(or `scripts/utest/`)* | Table-driven unit tests covering allow/force_ask/deny cases across secret paths, symlinks, shell pipelines, YubiKey git commands, artifact writes vs repo writes on `main`, and worktrees. |
| `AGENTS.md` & `docs/decision-log.md` | Document active `PreToolUse` guardrails and log `DEC-018`. |

---

## 5. Testing Strategy

1. **Unit tests (TDD Red → Green):**
   - Feed synthetic `PreToolUse` JSON payloads into `evaluate_pre_tool_use(...)`:
     - `.env`, `.env.production`, `.npmrc`, `~/.ssh/id_ed25519`, and symlinks to `.env` → `"deny"`, while `.env.example` and `backend/src/main.py` → `"allow"`.
     - `env | cut -d= -f1` and `ENV_VAR=1 pytest` → `"allow"`, while `printenv`, `set`, and bare `env` → `"deny"`.
     - `git status`, `git diff`, `git switch -c feat/x` → `"allow"`, while `git commit -m ...`, `git push`, `git fetch` → `"deny"`.
     - `write_file` to `artifactDirectoryPath/plan.md` while on `main` → `"allow"`, while `write_file` to `backend/src/main.py` on `main` → `"deny"`.
     - `git push --force` and `gh pr merge` → `"deny"`, while `gh pr create` and `git reset --hard` → `"force_ask"`.
2. **End-to-end smoke check:**
   - Pipe sample JSON payloads into `python3 scripts/pre_tool_use_hook.py` and validate exit code `0`, valid JSON `stdout`, and `<50ms` latency.

---

## 6. Decisions to Confirm Before Implementing

1. **Scope (repo `.agents/hooks.json` vs global `~/.gemini/config/hooks.json`):**
   - Rules 1–4 & 6 come from the **global** `AGENTS.md` (especially the YubiKey rule on `git fetch`/`commit`/`push`). Should those live globally in `~/.gemini/config/hooks.json` (protecting every repo on this machine) with only repo-specific checks in `.agents/hooks.json`, or should `.agents/hooks.json` in `light-score` carry the full set as a self-contained reference implementation?
2. **`PostToolUse` auto-formatting:**
   - Should the same PR remain strictly check/guard-only (`PreToolUse`), or also include an optional `PostToolUse` hook on `write_file|edit_file` to auto-run `ruff format` / `prettier` on touched files?
3. **Test location:**
   - Place the hook unit tests in a dedicated `scripts/utest/test_pre_tool_use_hook.py` wired into `just test`, or keep them under an existing `utest/` suite?
