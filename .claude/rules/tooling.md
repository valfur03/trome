---
paths:
  - "ios/scripts/**"
  - "ios/Makefile"
  - "ios/checks/**"
  - "Makefile"
---
# The build tooling: the setup standard, the shared build cache, the build gate and the git hooks

These rules are for a change to the scripts or the `Makefile` files of the app.

## Setup standard: v2

The setup standard of the factory (v2, 2026-11-04), one line per item: the command or file of this repo that meets it.

- **One quiet gate:** `make check` (the files of `ios/checks/`, through `ios/scripts/quiet.sh`); it ends with the line `check: OK (...)`.
- **E2E on the platform's runner:** XCUITest (`ios/UITests/`, `xcodebuild test-without-building`), on the one shared Simulator that each job resets.
- **No live service in the gate:** the unit tests replay `contracts/prim/`, the E2E tests use `--fake-trains`, and only QA uses `LIVE=1` (`.claude/rules/live-data.md`); no scheduled live run, since the PRIM key never leaves the main folder.
- **Few heavy tests, one per seam:** the seams of `.claude/rules/tests.md` and decision-9.
- **The full run:** `make full-run` (`ios/scripts/full-run.sh`) runs every check of the app on the head of `main` in a temporary worktree, with `FACTORY_CHECK_WHERE=main`.
- **Merge checks by changed paths, and the core checks:** `make merge` runs the core classes (`core_e2e_classes` in `ios/scripts/code-paths.sh`), `make release-run-check`, and the classes that `ios/scripts/e2e-paths.txt` gives to the changed files; an unmapped file of app code runs the full suite (`.claude/rules/tests.md`).
- **E2E retries set to 1, with a flaky report:** `make merge` and `make full-run` run `make e2e E2E_RETRY=1` (`-retry-tests-on-failure -test-iterations 2`); `ios/scripts/e2e-failures.py` names a test that passed only on its retry and writes `flaky` in the file `$TROME_CHECK_RESULT`, which the ledger reads.
- **The check ledger:** `<git common dir>/factory-checks.jsonl`, one line per check that runs through `ios/scripts/sim-lock.sh job` (not `make run`, `make simulator-wallpaper`, `make simulator-delete-old`), also for each check inside `make merge`, and one per `make server-check` (`ios/scripts/check-record.sh`, none on a CI runner); a write that fails never changes the job.
  Each line has the highest load and the lowest idle CPU of the Mac during the check (`ios/scripts/check-ledger.sh`, a sample of `iostat` every 10 s), passed or failed, so the load of the runs that pass can be compared with the load of the runs that fail.
- **One lane, with a status line:** the Simulator lock (`ios/scripts/sim-lock.sh`) and `make lane`.
  It is a `mkdir` lock, not `flock`: macOS has no `flock` command, and the PID check of the holder frees the lock of a job that died, which is what the standard wants from `flock`.
- **`factory.json`:** in the backlog's repo, with `merge`, `fast_test`, `full_run` (`make full-run`), `lane` (`make lane`) and `heavy` (the patterns of the commands that take the Simulator).
- **Backlog conventions** (labels, feedback by month): the Product Owner's side.

## The shared build cache

All worktrees share the compiled modules of the iOS SDK, in `~/Library/Caches/TROME/`.
It holds no code of the app, so two tasks never mix their build products.

- `make clean` does not touch it.
  Only the prompter runs `make clean-shared-cache` (a rule of `CLAUDE.md`, with "never delete the folder by hand").
  It waits for the running builds, and new builds wait for it (they print `Waiting: the shared build cache ... is being cleared`).
- `make build LIVE=1` does not use it, so it never holds a build with the real key.
  `make live-key-check` checks it.

## The build gate

`ios/scripts/build-gate.py` keeps the Mac quiet while a Simulator test run runs: many builds run at once, a test run runs alone.
A test run waits for the builds of every worktree to end, and new builds wait for it.
Why: on 2026-10-08 (TASK-324, TASK-330), the `swift test` of another worktree's `make check` ran next to the full E2E suite (Mac load 80 to 92 on 8 cores).
iOS then took 33 s instead of 2 s to start the process that runs the intent of a Live Activity button, so its own watchdog gave up on the tap at 30 s, and `SnoozeTests` failed.
No wait in a test can fix that: iOS itself drops the tap.

- A new heavy command (a compile, a test build, the unit tests, a script that runs `swift <file>`) runs through `$(BUILD_GATE)`, outside `$(QUIET)`, so its wait message shows.
  `$(XCODEBUILD)` already holds it, for a build that a script runs.
- A new Simulator test run puts `$(TEST_RUN_GATE)` right after `$(SIM_LOCK) job`.
  A command inside a held gate runs at once, so the build steps of a test run never wait for themselves.
- A test run waits at most 20 minutes for the builds, and a build at most 30 minutes for a test run; then each runs anyway and says so.
  Why: a hung `swift test` or a hung test run must not freeze every build and every Simulator job of every worktree.
- `make run` takes no gate: a QA session holds the Simulator for many minutes, and the builds of the other worktrees must go on.
- A script test that runs `swift`, `swiftc` or `xcodebuild` (or one of them through `xcrun`) runs itself through the gate (its first lines, as in `store-screenshots-test.sh`).
  `make test-scripts` puts `ios/scripts/tests/gate-guard/` first on `PATH`, so such a call outside the gate fails the test (TASK-438); a call by an absolute path skips `PATH`, so `build-gate-test.sh` refuses one in `ios/scripts/`.
- `ios/scripts/tests/build-gate-test.sh` checks the gate and this wiring of `ios/Makefile`.

## The checks of make check

Each check of `make check` is one file of `ios/checks/`: its line `CHECKS += <command>`, its step for the help of `make check`, its help line and its rule.
`make check` runs them in the order of the file names (`010-lint.mk`, ..., `150-test-scripts.mk`), and the root `Makefile` and both `make help` lists read them from there.
A new check is a new file, numbered to run where it belongs (the cheap checks before `build`), and it edits no shared line.
Why: when every check sat on the same long lines of both `Makefile` files, two tasks that each added a check conflicted at every rebase (four times in one day).
`ios/scripts/tests/check-list-test.sh` checks the wiring of each file, and that two new checks rebase onto each other with no conflict.

## The git hooks

`ios/scripts/git-hooks/` creates the Xcode project again after a `git pull`, a checkout, a merge or a rebase in the main folder (`ios/README.md`, section "Keep the Xcode project up to date").
The prompter turns them on with `make git-hooks`.

- **Never run `make git-hooks` or `make git-hooks-off`** (a rule of `CLAUDE.md`, with its reason).
  In a test, use a repo of your own (as `ios/scripts/tests/git-hooks-test.sh` does).
- The hooks do nothing in a worktree of an agent.
  The `make` commands create the project there.
- A hook must never leave the main folder dirty, and must never make a git command fail.
  `make test-scripts` checks both.
