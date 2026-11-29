---
paths:
  - "ios/scripts/sim-lock.sh"
  - "ios/scripts/simulator.sh"
  - "ios/scripts/tests/sim-lock-test.sh"
  - "ios/scripts/timing/**"
---
# The Simulator rules: their measurements, and the code of the second slot

This file holds the history behind the Simulator rules of `CLAUDE.md` ("Never a second Simulator on this Mac", "At most one Simulator job") and of `.claude/rules/simulator.md`, for an engineer who changes the lock scripts.
The rules themselves, each with its reason in one sentence, are in those two files.

## Why one Simulator job, and never a second Simulator

On 2026-09-26, each worktree booted its own Simulator: seven ran at once on the 8-core Mac, the load average went above 600, and the prompter could not work, so the lock lets one Simulator job run at a time.

Why not two Simulator jobs: TASK-62 added a second slot, for a second job when at least 25% of the CPU is idle, and measured it on 2026-09-27: once the second Simulator ran, the load reached 257 to 286, and the job in slot 2 ran about 3 times slower.
The prompter kept its code, but off (2026-09-27), then decided against it on this Mac (2026-09-28, after TASK-106); the wait and run times of TASK-63 are no reason to try it again.

**The code of the second slot.** The rule on it is in `.claude/rules/simulator.md`, and how it works is in the head and the usage of `ios/scripts/sim-lock.sh` (`RATP_SIM_SLOTS`, `RATP_SIM_MIN_IDLE_PERCENT`).
A change to two slots must also change this file, the rules of `CLAUDE.md` and `.claude/rules/simulator.md`, and `ios/README.md`; a change back to one slot runs `make simulator-delete` once, to delete the Simulators of slot 2.

Why QA has no Simulator of its own: TASK-84 booted one next to a full `make e2e` (2026-09-27): the load reached 326, the Mac did not answer for about 30 seconds, and the tests took 221 s instead of 133 to 152 s, so QA uses the shared Simulator and its lock.
The script of that measurement, `ios/scripts/timing/qa-load-check.sh`, boots a second Simulator outside the lock, so it never runs on this Mac: it stays only to measure another Mac, when the prompter asks.

Why no second Simulator at all: TASK-106 booted a Simulator next to the booted and idle `RATP-Shared`, with no job (2026-09-28): the load reached 333, and the Mac did not answer for about 64 seconds.
A boot with no other Simulator booted measured about 125 to 157, so it is the second Simulator that reaches the levels of TASK-62 and TASK-84; the prompter decided against every design with a second Simulator on this Mac (doc-3), and TASK-106 was closed.
