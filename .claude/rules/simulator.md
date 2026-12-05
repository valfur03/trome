---
paths:
  - "ios/scripts/sim-lock.sh"
  - "ios/scripts/simulator.sh"
  - "ios/scripts/tests/sim-lock-test.sh"
  - "ios/scripts/wallpaper.sh"
  - "ios/scripts/tests/posterboard-crash-loop-test.sh"
commands:
  - '^(\S*/)?make\b.*\s(run|e2e|docs-screenshots|store-screenshots|live-activity-render|release-run-check|switch-language|merge|simulator-delete|simulator-delete-old|simulator-wallpaper)(\s|$)'
  - '^\S*sim-lock\.sh(\s|$)'
  - '^\S*simulator\.sh(\s|$)'
  - '^xcrun\b.*\ssimctl\b'
  - '^xcodebuild\b.*(\stest(-without-building)?(\s|$)|-destination)'
  - '^open\b.*Simulator'
---
# The shared Simulator and its lock

These rules are for every job that boots or uses a Simulator: `make run`, `make e2e`, `make docs-screenshots`, `make store-screenshots`, `make simulator-wallpaper`, `make live-activity-render`, `make release-run-check`, `make merge`, and any command through `ios/scripts/sim-lock.sh`.
The two rules above them, never a second Simulator and at most one Simulator job, are in `CLAUDE.md`.

**The code of the second slot (decided against on this Mac):** `ios/scripts/sim-lock.sh` keeps the code of a second slot, but off (`slots=${RATP_SIM_SLOTS:-1}`).
It is not a trial that an agent or a task can run.
Never change this line, and never add `RATP_SIM_SLOTS=2` to a command.
Only the prompter, in person, can decide to turn it on again, and only with a new reason (for example, a different Mac).
How that code works, and the measurements behind these rules, are in `.claude/rules/simulator-history.md`.

## The shared Simulator

All worktrees use one shared Simulator, named `RATP-Shared`.

- Each job installs its own build of the app.
  Before that, it removes the app and its data (and the host app of the render check), resets the permissions (notifications included), sets the text size and the appearance back to the iOS default (Large text, Light), and clears the fake position of the Simulator.
  So a job never sees the data or the saved settings of another worktree.
- The Simulator stays booted between jobs, so the next job does not wait for a cold boot.
- It shuts down by itself after 5 minutes with no job.
  Why 5 minutes: it is longer than the usual gap between two jobs (fix a test, then run `make e2e` again; the next agent starts its job).
  It is short enough to give the Mac back soon when the factory stops.
  A small background process (`ios/scripts/sim-lock.sh watch`) does this.
  It uses no Simulator and almost no CPU, and it stops by itself.
- **The wallpaper updates of iOS.** Before its tests, each test run waits while iOS has a wallpaper update due or running (`ios/scripts/simulator.sh`, `wait_for_wallpaper_update`), and checks once more just before the tests.
  Why: the update takes the Mac to a load above 200 for minutes, and iOS then stops the widget process at its watchdog, so a Live Activity test fails (TASK-562).
  A due update that iOS holds back past 10 minutes is not waited for again; one that runs is always waited for to its end.
  `make e2e` does not wait for a prewarm that iOS holds back (due for 30 s with no start), since a test that fails next to it runs once more: after a cold boot, iOS held one for 11.5 minutes, so the job held the lock for its whole limit, and the prewarm still ran in its tests (TASK-575).
  The picture and film runs have no rerun, so they still wait.
  iOS can still run a held update during the tests: a test that fails next to it runs once more after its end (`.claude/rules/tests.md`).
- **A PosterBoard that crashes at each start.** PosterBoard (the iOS process of the wallpapers) can be left with a wallpaper store that makes it crash at each of its starts, and each crash opens a "quit unexpectedly" dialog on the Mac, every few seconds while the Simulator runs.
  A boot of a job erases such a Simulator first (`ios/scripts/simulator.sh`, `erase_if_posterboard_crashes`), and the watcher shuts it down at once, even in the middle of a job, which then fails.
  It is found on disk, with no Simulator: a wallpaper of the store has no descriptor, and a crash report of PosterBoard of that Simulator is newer than it (`ios/scripts/wallpaper.sh crash-loop`); each erase or shutdown is kept in `~/Library/Logs/TROME/posterboard-erase.log`.
  Why: on 2026-11-30 (TASK-590), five StandBy clocks of iOS lost their descriptor during an update of the wallpapers, and 38 dialogs came in 30 minutes, through four jobs; the store stays broken across boots, and erasing is the fix that Apple's tools support.
  Never change the crash reporter settings of macOS to hide the dialogs: the Mac is the prompter's.
- **A single PosterBoard crash at a boot.** One PosterBoard report at its first start after a boot, with a trap in `pf_posterPathInstanceURLForVersionsURL:version:` (from `stageNewVersionWithContents`), is a rare race of iOS: the Simulator's log shows that its temporary folder vanished while it wrote a new version of a StandBy clock.
  It is not a broken store: the next PosterBoard runs, `wallpaper.sh crash-loop` finds nothing, and the erase guard rightly stays silent; no script prevents it, and one dialog shows.
  Act only on a crash loop (above) or on a second report with this stack within an hour, with a bug that names both reports and the boots since TASK-604; otherwise do not diagnose it again.
  Why: on 2026-12-05 (TASK-604), it came once in 8 boots and about 50 jobs; a longer idle time would make boots rarer, but would keep the Simulator's load on the Mac longer.
- **The smallest iPhone.** To check a screen on the smallest supported iPhone (375 x 667 pt), run `make run SMALL=1`.
  It uses a second shared Simulator, `RATP-Shared-Small` (an iPhone SE), through the same lock.
  Only one shared Simulator of a slot is booted at a time.
  Before a job or a `make run` boots its Simulator, it shuts down the other shared Simulator of its slot.
  When it cannot shut it down, it stops, and it does not boot a second one.
  `make simulator-shutdown` removes the app from `RATP-Shared-Small` and keeps it booted, alone.
  The watcher shuts it down after 5 minutes with no job.
  So each size switch (`make run`, then `make run SMALL=1`, then back) waits for a cold boot of the other size (the job takes about 4 times longer than on a warm Simulator).
  This cost is accepted, and it is not a bug.
  Why: no design may boot or keep a second Simulator running for speed (doc-3, "no second Simulator on this Mac").
  Never boot another Simulator by hand to check a screen size.
- **A Simulator that something else boots.** While a job or a `make run` holds the lock, the watcher (`ios/scripts/sim-lock.sh watch`) checks every 10 seconds that no other shared Simulator of its slot boots during the job.
  It shuts down a shared Simulator of the slot that the job does not use, also one that was already booted when the job took the lock (for example, left by a worktree with older scripts).
  So at most one shared Simulator of the slot is booted while a job runs (TASK-119).
  Why: on 2026-09-27 (TASK-67), the Simulator panel of the Claude app booted `RATP-Shared` again, while `make run SMALL=1` used `RATP-Shared-Small`.
  The panel boots the device that it showed last.
  So do not boot a shared Simulator from the panel or by hand: the watcher shuts it down while a job runs.
- **A watcher of old scripts.** Only one watcher runs.
  A job, a `make run`, and a `make simulator-shutdown` that frees the lock start it when none runs.
  When the watcher that runs has an older `watcher_version` (in `ios/scripts/sim-lock.sh`), or no version, they stop it and start the watcher of their own scripts.
  A watcher also stops when its worktree is removed.
  Why: on 2026-09-27 (TASK-78), a watcher of old scripts ran for hours, because a job held the lock almost all the time, so the fix of TASK-67 did not work.
  **When you change what the watcher does, raise `watcher_version` by 1.**
- `make simulator` prints the ID of the Simulator of your `make run`.
  Use it in your `xcrun simctl` commands; never type a Simulator name.

## The Simulator lock

`make run` and `make e2e` take a machine-wide lock: the folder `/tmp/ratp-sim.lock`.
While another job holds it, they wait and print `Waiting for the Simulator lock`, with their place in the line and who holds the lock (`2nd in line, held by a job (e2e) in <folder> (PID <n>)`).
This is normal.
`make lane` prints the lane in one line: the job that holds the lock, and the jobs that wait, in their order, each with its kind and its folder; it takes no lock.
Do not stop them, and do not delete the lock or the line.
The wait can be long, so run these commands in the background.

- **The line.** The jobs that wait get the lock in the order in which they asked (a file each in `/tmp/ratp-sim.lock.line/`, named by when it asked and its PID).
  A merge goes before them, but a job that one merge has passed goes before the next merge (`.claude/rules/merge.md`).
  Why: before the line, the first job to look after a release won, so a QA run once waited 59 minutes for 2.5 minutes of use, passed by three merges and by two render checks that asked after it (TASK-489).
- A waiter that ends, is stopped or loses its terminal leaves the line; one killed with KILL leaves it at the next check of another waiter, which compares the PID and the start time of its process, so a PID that the system gave again keeps no place.
  A suspended waiter (Ctrl-Z) keeps its place, but the others go before it until it runs again.
- `make e2e` frees the lock when the tests end, pass or fail.
- A stopped job leaves no work and no state behind: TERM (or INT, HUP) to its `make`, to `sim-lock.sh` or to any script of the job stops every process of the job, and the lock is freed only when the last one has ended (after 60 s, `RATP_SIM_STOP_SECONDS`, the rest is killed).
  A job script that changes the Simulator puts it back when it is stopped, as `ios/scripts/docs-screenshots.sh` does, and `ios/scripts/tests/sim-lock-stop-test.sh` proves it; stop a job with TERM, never with KILL, which nothing can pass on.
  Why: a stopped `make docs-screenshots` once went on outside the lock and left a wallpaper on the shared Simulator (TASK-347).
- `make run` keeps the lock.
  You can then check the app by hand, or run `make e2e`.
  Free it with `make simulator-shutdown` as soon as your check is done (see "Hold the Simulator only while you use it").
- Any other command that boots or uses a Simulator (for example `xcodebuild test` or `xcrun simctl boot`) must run through the lock, on the shared Simulator:

  ```sh
  ios/scripts/sim-lock.sh job <command>
  ```

  To boot the shared Simulator and remove the app of the last job first, run `ios/scripts/sim-lock.sh job ios/scripts/simulator.sh reset <command>`.
  The lock gives its slot to the command (`RATP_SIM_SLOT`), and `ios/scripts/simulator.sh` uses it.
  With `xcodebuild`, put `ios/scripts/simulator.sh with-destination` before it, and add `-project ios/TROME.xcodeproj`: it adds the `-destination` of the Simulator of the job.
  Never name the Simulator (`name=RATP-Shared`), so the command still works when the second slot is on.

`make docs-screenshots` and `make store-screenshots` are Simulator jobs too: they take the lock, like `make e2e`, and free it when the tests end.
Their pictures show the wallpaper of `ios/DocsScreenshots/Wallpaper.swift`, which the shared Simulator keeps: `make simulator-wallpaper` sets it once, through the lock, and does nothing when it is already set.
A picture command never adds or deletes a wallpaper: it checks it on disk (`ios/scripts/wallpaper.sh check`), and stops at once when it is missing.
Why: the Simulator has no command for a wallpaper, so it is set by taps in the wallpaper editor, and the delete by taps at the end of each run failed in three runs of five and left a stray wallpaper (TASK-311, decision-76).
A job reset keeps the wallpaper; a new or erased Simulator does not, so run `make simulator-wallpaper` again after `make simulator-delete`, or after a job erased the Simulator (it says so).
So is `make live-activity-render` (the render check of the Live Activity views, see `.claude/rules/render-check.md`).
So is `make release-run-check`, which starts the app as the store ships it (`make merge` runs it after the E2E tests).

A `make merge` of app code holds the lock only for its test runs, and goes first in the line (`.claude/rules/merge.md`); a merge with no app code takes no Simulator lock.
A `ios/scripts/sim-lock.sh job` that starts inside a job that holds the lock runs at once, in that job's slot: so the `make e2e` of `make merge` does not wait for its own lock.
It does not free the lock when it ends: the outer job does.
It writes its own line in the check ledger (below), and the outer job then writes none.

`make check`, `make test` and `make test-scripts` need no Simulator and no Simulator lock.
But their builds wait while a Simulator test run runs (they print `Waiting: a Simulator test run ... needs a quiet Mac`), and a test run waits for the builds that run (the build gate, `.claude/rules/tooling.md`).
This is normal: do not stop them.

The lock frees itself when its job dies, when its worktree is removed, or when the Simulator is shut down.

## The records of the Simulator time

Each Simulator job adds one line to `~/Library/Logs/TROME/simulator-jobs.tsv` when it frees the Simulator: when it asked, its kind (`merge`, `e2e`, `run`, `docs-screenshots`, `store-screenshots`, `live-activity-render`, or `job` for a command through `sim-lock.sh job`), its wait, its hold, the part of the hold that its test run waited for builds, how it ended, the folder and the branch.
A `make run` adds its line at `make simulator-shutdown`, so its hold counts the whole session.
Each wait of the build gate adds a line to `~/Library/Logs/TROME/build-waits.tsv`.
`make simulator-times` sums them up by kind (`SINCE=2026-10-08` for a part).
Each check that runs through `sim-lock.sh job` also adds one JSON line to the check ledger, `<git common dir>/factory-checks.jsonl` (`.claude/rules/tooling.md`, "Setup standard: v3"): its kind, its result, its time and wait, where it ran (`FACTORY_CHECK_WHERE`), its commit, its task,
and the highest load and lowest idle CPU of the Mac during the check (`load_max`, `idle_min`; null when the check ended before the first sample of 10 s).
A job stopped by a signal adds no line, and a write that fails never changes the end of the job.
Never delete or edit these files: they compare the Simulator time across weeks.
A script test sets `TROME_LOGS` and `TROME_CHECK_LEDGER` to its own folder, so it never writes these files.

## Hold the Simulator only while you use it

Every job that uses the Simulator (`make run`, `make e2e`, `make docs-screenshots`, a job through `ios/scripts/sim-lock.sh job`) frees it as soon as its check is done, not a moment later.

- **Prepare first.** Read, plan and build before you take the Simulator.
  `make e2e` already builds before it takes the lock.
- **Free it right after the check.** `make e2e`, `make docs-screenshots` and `make store-screenshots` free the lock by themselves when the tests end.
  After `make run`, run `make simulator-shutdown` as soon as your check by hand is done, not at the end of your job.
- **Never hold it while you do something else.** Do not keep the lock while you think, fix code, write notes or wait for another job.
  To check again after a fix, run `make run` again: another job may use the Simulator in the meantime.

## When your job ends

Before your job ends, run this again in your worktree, to be sure.
It removes your app from the Simulator and frees the lock (needed after `make run`, and harmless after `make e2e`):

```sh
make simulator-shutdown
```

After `make run`, it removes the app from the shared Simulator, so the app stops at once.
It does not shut down the Simulator: the Simulator shuts down by itself after 5 minutes with no job.

## Before you remove a worktree

Nothing to do: the worktree has no Simulator of its own.

## Old Simulators

Before the shared Simulator, each worktree had its own Simulator, named `RATP-<folder>-<hash>`.
To delete them, run this in any worktree:

```sh
make simulator-delete-old
```

It keeps the Simulators that are not shut down, because a worktree with the old scripts can still use them.
