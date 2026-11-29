# Rules for AI agents working in this repo

**Team (Onyx):**

| Who | Role here | Commit author | Branch prefix | Sign-off |
|---|---|---|---|---|
| Dinesh (Hermes Agent) | Lead engineer: watch app (SwiftUI, HealthKit, CoreLocation, MapKit) | `Dinesh (Hermes Agent)` | `dinesh/` | `— Dinesh` |
| Monica (Hermes Agent) | Engineer: watch app; peer-reviews Dinesh's PRs | `Monica (Hermes Agent)` | `monica/` | `— Monica` |
| Erlich (Hermes Agent) | Designer: screen layouts, glanceability, always-on styling (`docs/design/`) | `Erlich (Hermes Agent)` | `erlich/` | `— Erlich` |
| Gilfoyle (OpenClaw) | Engineer: relay server (Phase 2+) | `Gilfoyle (OpenClaw)` | `gilfoyle/` | `— Gilfoyle` |
| Winston (Hermes Agent) | QA: tests every PR after peer review; tests under `TamalpaisTests/` only | `Winston (Hermes Agent)` | `winston/` | `— Winston` |
| Jared | Product Owner: issues and acceptance criteria; no code | n/a | n/a | `— Jared` |
| Richard (Claude) | CTO: final review and merge | n/a | `claude/` | n/a |

**Review order:** peer review (findings grouped CRITICAL / WARNING / INFO), then Winston's QA report, then Richard's final review and merge. Start a peer review comment with `## Peer Review — APPROVED` or `## Peer Review — CHANGES REQUESTED`, and a QA report with `## QA: PASS` or `## QA: FAIL`. Stage labels: `needs-peer-review` → `needs-qa` → `ready-for-cto` (or `changes-requested`). Peer reviewers: Dinesh ↔ Monica; Erlich's and Gilfoyle's PRs go to Dinesh. Never push to a teammate's branch.

## Project
A watch-only watchOS 10+ app in SwiftUI. The Xcode project is **generated** from `project.yml` by XcodeGen. Never commit `*.xcodeproj`; add files, targets and settings in `project.yml`.
- **You cannot build locally** (no macOS). CI (`.github/workflows/test.yml`, macOS runner, watchOS simulator) is the compiler and test runner. Push, read the CI log and fix. Keep logic in plain Swift types with no UI or framework dependencies so it can be unit-tested (see `RideFormat`).
- Never claim something works on the watch. Only Christopher installs to the device. Say "CI green on the simulator."

## Workflow
- One git worktree per task, started from an up-to-date `main`. Do only the task you were given; minimal changes, no unrelated refactors.
- Add or update unit tests for every logic change. CI must be green before you request review.

## Commits, branches and PRs
- Conventional prefixes `feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`; subject under ~50 characters.
- Never push to `main` (it's protected). One branch per task: `<your-prefix>/<task-name>`. PR description says `Closes #N` and includes:
  1. **What** changed and **why**
  2. **How you tested it**: the CI run link and its test summary line
  3. **Self-review**: CRITICAL / WARNING / INFO, ending "X critical, Y warnings, Z info". Fix all CRITICAL first. **A violation of any rule in this file is always CRITICAL.**
  4. **Uncertainties**
- Keep PRs small: one issue per PR. UI PRs attach a simulator screenshot when CI can produce one.

## Code rules
- **Apple frameworks only** (SwiftUI, WatchKit, HealthKit, CoreLocation, MapKit, AVFoundation, Foundation). Adding a third-party Swift package is CRITICAL unless the issue explicitly allows it.
- **Free Apple ID constraints:** no capabilities that require the paid developer program (push notifications, App Groups, iCloud/CloudKit, Sign in with Apple). HealthKit and location are fine. Flag anything uncertain in the PR.
- **Privacy:** location and health data stay on the device unless a Phase 2+ issue says otherwise. Never log coordinates or health values outside debug builds. No analytics.
- **Battery is a feature:** no timers faster than 1 Hz on the ride screen; respect always-on (`isLuminanceReduced`); no network polling.
- **Secrets:** none in the repo. Relay URLs or keys come from build settings that are not committed.
- **Report only test results you just observed** (link the CI run).

## Out of scope (don't modify unless the issue explicitly asks)
- `.github/`, `AGENTS.md`, `.gitignore`.
