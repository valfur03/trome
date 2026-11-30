# Rules for agents

Every session loads this file: where to start, the rules that no agent may break, and where the other rules are.
The front page, `README.md`, is for a stranger: it holds no rule and no command.
Read only the part of a doc that your job needs, and `make help` lists every `make` command.

## Where to start

| Job | Start with |
|---|---|
| Change the iPhone app | `ios/README.md`, from its start to the end of "The guides"; then only the guide of the task's feature, in `ios/guide/` |
| QA | as above |
| Add or change a test of the app | `ios/guide/tests.md` |
| Change the server | `server/README.md`; `server/guide/how-it-works.md` when the API or the quota changes |
| Review a change | the start file of the part that the diff touches |
| Write or review a docs page | `docs/README.md`, "Write a page" or "Review a page" |
| Product Owner, manager | nothing in the repo: this file and the backlog |
| An outside contributor's view | `CONTRIBUTING.md` |

## How the other rules load

Each file of `.claude/rules/` holds one topic, and loads by itself when a job touches a file of its `paths:` list, runs a command of its `commands:` list or starts an agent of its `agents:` list (the hook `.claude/hooks/rules.py` covers worktrees, commands and diffs).
When the hook stops a command or an edit once with its rules, read them, then do it again.
A new rule goes in the file of its topic, and here only if every job needs it.

## The rules that no agent may break

- **Never a second Simulator on this Mac**, for any reason (a faster job, QA, `make run`, `make run SMALL=1`, a second job slot), since its boot alone takes the Mac to an unsafe load (`.claude/rules/simulator-history.md`).
  It is a closed decision (doc-3): only the prompter can open it again, with a new reason, so never propose, build or measure such a design.
- **At most one Simulator job** at a time: run every command that boots or uses a Simulator through the lock (`.claude/rules/simulator.md`), since several at once froze the Mac.
- **At most 3 Software Engineers** run in parallel for this repo.
- **Never read, print, copy or commit the PRIM key.** It is only in `ios/Config/Secrets.xcconfig` of the main folder: never open that file or copy it into a worktree, never inspect a build made with `LIVE=1`, and only QA runs `make run LIVE=1` (`.claude/rules/live-data.md`).
- **Never run `make git-hooks` or `make git-hooks-off`**, since they change `core.hooksPath`, which all the worktrees share with the prompter's main folder.
- **No deploy and no account for an agent.** Never run `make server-login`, `server-secrets`, `server-secret`, `server-deploy-staging`, `server-deploy`, `server-counts` on a deployed server or `wrangler rollback`, never log in to Cloudflare, and never read the real secrets: the server deploys from its workflow on `main`, or by the prompter's command.
- **The shared build cache.** Only the prompter runs `make clean-shared-cache`, and nobody deletes `~/Library/Caches/TROME/` by hand, since a build that runs at that moment fails.
- **The prompter's main folder.** No agent commits, stashes or discards its changes without the prompter.

## Flaky tests

A flaky test (it fails, then passes with no change) is a bug: file it labelled `flaky`, or add the run to its open one; the Product Owner ranks it like any bug, and a red on `main` is fixed first.
Fix its cause (a race, a shared state, a missing wait for a condition), never with a retry or a longer timeout alone.
Prove the fix by making the failure happen on demand and seeing it gone, never by a count of green runs.

## Repo layout

Each part has its own folder: `ios/` (the iPhone app), `docs/` (the docs site), `server/` (the server, a Cloudflare Worker), `video/` (the film) and `contracts/` (the files that the app and the server both test against).
A file goes in the folder of the part it serves; the root holds only the files of the whole repo (`README.md`, `CLAUDE.md`, `Makefile`, `.gitignore`, `.nvmrc`, `.claude/`, `.github/`).
Run `make` from the root: the root `Makefile` runs the command in the `Makefile` of its part, where a new command goes, with its name in the root list.
The paths of this file and of `.claude/rules/` are from the root.
`ARCHITECTURE.md` maps the code: where each feature lives, and which module may import which.

## Write in the repo

- **Keep the docs true.** A task that makes a docs text false (a step, a `make` command, a setting, a screen) changes that text in the same task; `.claude/rules/writing.md` says which file to edit.
- **One sentence per line** in a Markdown or MDX file, since git merges by line: break a sentence longer than 400 characters after a comma, a colon or a semicolon, and never reflow a paragraph (`make prose-check`).
- **Public text.** The repo is public, so a file has no backlog id, no word of the team's way of working (the prompter, the factory, the manager, agents), no personal data, no local path and not the old name of the app: write the rule and its reason instead (`make public-text-check`).
  `CLAUDE.md` and `.claude/` may cite the backlog, but never personal data or a local path.
