---
name: run-bead
# The coordinator only routes work, so Sonnet is enough; each agent keeps its own model.
model: sonnet
description: Run one Beads (`bd`) issue through planner, implementer, reviewer and reviser agents (max 3 review rounds), then commit it on its own jj bookmark or git branch for the owner to review. Use when the user runs "/beads-workflow:run-bead <id>", asks to run or implement a bead by ID, or approves implementing a bead just discussed (e.g. "go ahead") - never implement a bead inline. Use run-epic for an epic.
---

# Run bead

Input: one bead ID. You are a thin coordinator: agents do the work, you pass
bead IDs and read their short returns (see "Rules").

## Version control

Detect once per run: if `jj root` succeeds, use jj, even when a `.git` sits
next to it (colocated repo); otherwise use git. Pass `vcs: jj` or `vcs: git` to
every agent, so the check lives only here. The steps name a row of this table,
never a raw command:

| Operation | jj | git |
|---|---|---|
| status | `jj status` | `git status --porcelain` |
| log | `jj log` | `git log --oneline` |
| split | `jj split <files> -m "<msg>"` | `git switch -c <branch>`, `git add -- <files>`, `git commit -m "<msg>"` |
| commit | `jj describe -m "<msg>"` | `git switch -c <branch>` (skip it if `split` already made the branch), `git add -A`, `git commit -m "<msg>"` |
| branch | `jj bookmark create <branch>` | nothing: `commit` already made it |
| next | `jj new` | nothing: HEAD is already on the new branch |
| change id | `jj log -r @- --no-graph -T 'change_id.short()'` | `git rev-parse --short HEAD` |
| parent | `<rev>-` | `<rev>~1` |
| checkout | `jj new <rev>` | `git switch --detach <rev>`; to go back to a branch tip, drop `--detach` |
| bisect | `jj bisect run --range '<good>..<bad>' -- bash -c '<command>'` | `git bisect start <bad> <good>`, `git bisect run bash -c '<command>'`, `git bisect reset` |
| park | `jj describe -m "wip(<id>): parked"`, note the ref `jj log -r @ --no-graph -T 'change_id.short()'`, then `jj new @-` | `git stash push -u -m "wip <id>"`; the ref is `wip <id>` |
| unpark | `jj squash --from <ref> --into @` | `git stash list` to find the entry `wip <id>`, then `git stash pop stash@{<n>}` |
| landed | `jj log -r '<change> & ::trunk()' --no-graph -T 'change_id.short()'`: landed if it prints the ID; fails or prints nothing if not | `git merge-base --is-ancestor <change> <main>` (`<main>` is `origin/HEAD`, else `main`): landed if it exits 0 |

In git, each bead's branch starts from the previous bead's branch, so the
branches stack like jj bookmarks. If `git switch -c` fails because the branch
exists, pick another name; never reset or overwrite a branch.

## Sync beads

Beads may also change elsewhere (another machine, a cloud agent), and they
meet only on the Dolt remote. First run `bd dolt remote list`:

- It prints `No remotes configured.`: skip the pull and the push. The local
  database is the only copy, so nothing can be stale.
- It fails (e.g. no beads database): stop and report the exact error.

- **Pull at the start**, before any check: `bd dolt pull`. If it fails, stop
  and report the exact error: working on stale beads can redo or undo work.
- **Close landed beads**, right after the pull: for each bead from
  `bd list --label needs-review --json`, run `landed` on its `metadata.change`.
  Landed -> `bd close <id> --reason "landed on main"`. `bd close` refuses a bead
  whose blocker is still open, and a stack lands blockers together with the
  beads they block: repeat the pass until it closes nothing more, never
  `--force` (a refusal that remains means a blocker that has not landed).
  A bead without `change`,
  or whose change no longer exists (squashed, rewritten), stays open: list it
  in the report so the owner checks it. Landing on main is the owner's
  approval, so closing here needs no extra word from the owner, and nobody has
  to remember to close each bead by hand.
- **Push at the end**, before the final report: `bd dolt push`, so labels,
  notes and metadata reach the remote. If it fails, put the command and error
  in the report; the commits are safe either way.

`run-epic` does each once per run, not per bead.

## Before you start (single bead only)

Pull first (see "Sync beads"). Stop with a one-line reason if any check fails:

- The bead is not closed, and has neither the `needs-review` nor the `human` label.
- Every `blocks` dependency is closed or has `needs-review`. A `needs-review`
  blocker counts as done because its commit is already in the stack: check
  with `log` that the working copy (jj `@`, git `HEAD`) sits on top of it.

## Gate commands

Read the `## Quality gates` section of the project's root `CLAUDE.md` and pick
the row for the area the bead touches. No section or no matching row: ask the
owner for the gate command before step 2. In the same question, suggest the
test runner's parallel mode (for example `pytest -n auto`, `make -j`): the gate
runs several times per bead, so its speed multiplies, but parallel runs suit
only tests that share no temp folders, ports or databases, so the owner
decides. Offer to save the answer as a row of the `## Quality gates` table
(create the section if missing). Accepted: add it to the root `CLAUDE.md` and
commit it alone, before the first bead, with message
`docs(claude): add quality gate for <area>` plus the attribution trailers, so
later runs do not ask again. Declined: use the answer for this run only.

## Steps

1. **Pre-flight.** `bd show <id> --json | jq '.[0] | {title, acceptance_criteria, design, parked: .metadata.parked}'`.
   `parked` set (a re-run): `unpark` it so the earlier work and tests come
   back, then `bd update <id> --unset-metadata parked`.
   No acceptance criteria, or larger than the size rule below: write the
   question with `bd update <id> --append-notes "..."`, `bd label add <id> human`, stop this bead.
   **Size rule.** A bead fits when it is one concern in one app (a shared
   crate counts as part of the app that owns it), touches up to about 15 files
   or 500 changed lines not counting tests, and adds at most one migration.
   Mechanical caller updates (a new parameter passed through) do not count.
   Larger: ask the owner to split it. The planner applies the same rule to its
   design and returns `BLOCKED: human` when the design breaks it.
2. **Plan and write tests.** Run `beads-workflow:planner` with the bead ID, `vcs`
   and the gate command, and wait for it as in "Waiting for agents". The
   planner writes the unit tests and the design (the
   `design` field); the implementer applies that design. `BLOCKED: human` -> stop
   this bead. `SKIP` -> step 3. `DONE` -> freeze the tests: read `.[0].metadata.tdd_files` from `bd show`,
   run `shasum <files> | shasum` with the paths written out, then copy the
   printed hash into `bd update <id> --set-metadata tdd_sum=<hash>`.
3. **Implement.** Run `beads-workflow:implementer` with the bead ID, `vcs`,
   the gate command, and the known pitfalls if any (run-epic only: its
   "Known pitfalls" section). `BLOCKED: human` -> stop this bead.
4. **Gate.** Run each gate command yourself as a plain line (see "Rules"),
   in one foreground Bash call with `timeout: 600000`, with its output sent
   to a file: `<command> > /tmp/bd-gate-<id>.log 2>&1`.
   Test logs are long and would fill your context on every run, so use only
   the exit code the Bash tool reports; on a failure, read
   `tail -n 30 /tmp/bd-gate-<id>.log`. Exit 127 means command not found, not
   a failed gate: fix the command.
   Record `bd update <id> --set-metadata gate=pass|fail`. On a failure, write
   `GATE FAILED: <command> exited <code>` plus those lines into the findings
   (`bd update <id> --set-metadata "findings=..."`), run
   `beads-workflow:reviser`, and skip the review this round.
5. **Review loop, max 3 rounds.** Before each review, if `tdd_sum` is set, run
   the same `shasum` command again. A different hash means the frozen tests
   were changed: append `blocker - test files changed after planner` to the
   notes, flag `human`, stop this bead (the originals cannot be restored, so
   the owner decides). Then `bd update <id> --unset-metadata verdict` so an old
   verdict cannot be read as new. Run `beads-workflow:reviewer`
   (bead ID, round number, `vcs`, and the known pitfalls if any), then read
   `bd show <id> --json | jq -r '.[0].metadata.verdict // empty'`; if empty,
   use the `VERDICT:` line of its return.
   - `CLEAN` -> step 6.
   - `ISSUES` with a blocker marked `needs owner` in the findings -> append
     that blocker to the notes (the owner answers there), flag `human`, stop
     this bead. No agent can fix it, so the fix loop would only cost runs.
   - Other `ISSUES` -> run `beads-workflow:planner` with `mode: findings` (bead
     ID, `vcs`, gate command), so each testable blocker gets a failing test
     from the planner (wait as in "Waiting for agents"). `BLOCKED: human` -> stop this
     bead. Freeze again: the step 2 `shasum` over the new `tdd_files`, record
     `tdd_sum`. Then run `beads-workflow:reviser` (bead ID, `vcs`, gate
     command), which follows the reviewer's `fix_plan`, run the gate, review again.
   - Still `ISSUES` after round 3, or no verdict anywhere: flag `human`, stop this bead.
6. **Commit.** Run `status`: every changed file must belong to this bead, or
   be listed under `Unrelated changes:` in the implementer's or reviser's
   return (a formatter touched it; formatting only). Anything else (another
   session, a leftover agent) -> stop and ask the owner.
   Then check earlier beads' frozen tests: for each bead with `needs-review`
   and a `tdd_sum` (`bd list --label needs-review --json`), run the step 2
   `shasum` over its `tdd_files`. A different hash (or a missing file) means
   this bead changed them. Do not block: a change of shape can require it,
   and the reviewer has checked it. Record
   `bd update <id> --set-metadata frozen_changed="<bead-id> ..."`, store the
   new hash as that bead's `tdd_sum`, and name it in the report.
   Formatting-only files: `split` them first, message
   `style(<area>): format <paths>` plus the attribution trailers, so they sit
   in their own commit below the bead, on the bead's branch. No new gate run:
   the files on disk do not change, and the gate already passed on them.
   Run `commit` with a Conventional Commit message (`type(scope): summary`) plus
   the session's attribution trailers, branch name `<type-short-summary>`; then
   `branch` and `next`, so the next bead stacks on top. Then
   `bd label add <id> needs-review` and
   `bd update <id> --set-metadata bookmark=<branch> --set-metadata change=<change id> --set-metadata rounds=<n>`
   (key `bookmark` in git too). Leave the bead open.

## Waiting for agents

Never end your turn while an agent runs. The agent's completion notice does
not always wake you, so a turn ended "to wait" can stay idle until the owner
types something. Wake yourself with a background command instead: its exit
always re-invokes you. This applies to every agent run: planner, implementer,
reviewer, reviser and, in run-epic, the diagnoser and the epic-reviewer.

1. Pick a fresh run ID for every agent run (for example the output of
   `date +%s`, copied in) and put `Run ID: <run-id>` in the agent's prompt.
   Each agent sets `agent_done=<run-id>` on the bead as its very last action.
   A fresh ID means a marker left by an earlier run, or an earlier round, is
   never mistaken for this one.
2. In the same step as starting the agent, start the watcher with
   `run_in_background: true`:
   `bash <skill base directory>/../../scripts/wait-agent-done.sh <bead-id> <run-id>`
   The loop lives in the script, so the "no loops" rule below still holds. A
   third argument sets the timeout in seconds (default 1800).
3. Exit 0: the agent is done. Read its return, then `TaskStop` it (see Rules),
   then check its work as usual (hash, gate, `status`).
4. Exit 1 (timeout): the agent stalled or died. `TaskStop` it and run
   "Stopping a bead" below; run-epic then goes on with the next bead.

## Notes vs findings

The bead notes are the owner's record: questions to the owner and the
answers. Only ever append to them (`--append-notes`); never replace them with
`--notes`. Review findings, gate errors and the reviser's replies live in the
`findings` metadata instead: they are replaced each round, and the reviewer
removes the key when the review is clean.

**Stopping a bead.** Whenever a step says "stop this bead", run `status`
first. If agents changed files, `park` them and record
`bd update <id> --set-metadata parked=<ref>`. Partial work left in the
working copy would leak into the next bead's commit, the full suite and the
epic review; parked, it waits for the re-run.

An agent that stops at its turn limit returns partial output with an agent ID:
resume it once; if it still does not finish, flag `human`.

## Final report (single bead only)

Push first (see "Sync beads"). Short. Do not restate findings. Print one of:
- ready for review: the branch, the command to view it (`jj show <branch>` or
  `git show <branch>`), `metadata.rounds`, the beads in `frozen_changed`
  (their frozen tests were changed), and each `assumption:` from
  `metadata.tdd` (the frozen tests encode them, so the owner must see them)
- needs the owner's decision: the bead ID and the question from its notes
- not started: the failed check from "Before you start"

Also print the beads closed as landed, the `needs-review` beads whose change
could not be found, and the push result, or `beads sync: skipped (no remote)`.
For a bead ready for review, end with the owner's next step: approve it by
landing the branch on main; the next run closes the bead.

If the bead has `rules` metadata (`bd show <id> --json | jq -r '.[0].metadata.rules // empty'`),
list them under "Proposed conventions" and ask the owner as in run-epic's
"Proposed conventions".

## Rules

- Never push code, never close a bead the owner has not landed on main: the
  owner approves first. Pushing beads (`bd dolt push`, see "Sync beads") and
  closing landed beads (see "Close landed beads") are the exceptions. Never closing
  includes `bd human respond`, which closes the bead. When the owner answers a `human`
  bead, add the answer with `bd update <id> --append-notes "..."`, run
  `bd label remove <id> human`, and run the bead again.
- One branch per bead, stacked in order.
- Stop every agent (`TaskStop <agent-id>`) as soon as you have read its return,
  and always before the next gate run. An agent can report DONE while its
  background commands still run (its notice then says it is waiting on its own
  background work): a test run of its own would overlap yours and make it
  flaky, and it can keep editing files after the commit, landing them in the
  next bead's change.
- An agent's return arrives before the agent has stopped: it can still run
  commands (a formatter, `jj restore`) for a few seconds. Before you read or
  hash any file an agent wrote, wait for its `agent_done` marker ("Waiting for
  agents"); the return alone is not enough. Never end your turn to wait.
- Keep your own context small: never read a diff or files, never copy agent output.
- Write every command out in full: no shell variables (`$?`, `H=$(...)`),
  loops or heredocs. Claude Code cannot check them and asks for approval, and
  fish does not split a variable into words. Copy values such as a hash or a
  change id from one command's output into the next command.
