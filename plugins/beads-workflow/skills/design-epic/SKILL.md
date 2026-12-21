---
name: design-epic
description: Design a Beads (`bd`) epic before its child beads are created or run - parts and owners, contracts between parts, data flow, migrations, build needs and a proposed split into beads - recorded in the epic's design field for the owner to approve. Use when the user runs "/beads-workflow:design-epic <id>", asks to design or architect an epic, or after a grilling session when the next step is turning its decisions into beads. run-epic needs an approved design.
---

# Design epic

Input: an epic bead ID, and optionally the path of a grill handoff (a file of
settled decisions). You coordinate; the `beads-workflow:architect` agent
writes the design. The design lives in the epic's `design` field, not in a
file in the repo, so the planners and the epic reviewer read it with `bd show`.

Why: each bead's planner sees only its own bead, so gaps between beads (a part
nobody owns, contracts that disagree, a bead too big to fit) otherwise surface
mid-run or only at the epic review, after the code is written.

## Steps

1. **Sync.** Follow run-bead's **Sync beads** pull step
   (`${CLAUDE_PLUGIN_ROOT}/skills/run-bead/SKILL.md`). Detect `vcs` as run-bead
   does. Check the ID is an epic (`bd show <id> --json | jq -r '.[0].issue_type'`);
   if not, stop with a one-line reason.
2. **Run the architect** with the epic ID, `vcs`, the handoff path if given,
   and a fresh `Run ID`, and wait for it as in run-bead's "Waiting for agents"
   (the watcher takes the epic ID). Stop it (`TaskStop`) once its marker is set.
3. **Show the owner** a short summary, not the whole design: the parts, the
   contracts in one line each, the proposed beads, and each open question with
   its recommendation (from the epic notes). Say how to read it in full:
   `bd show <epic>`.
4. **Owner answers.** For each answered question, append the answer to the
   epic notes (`--append-notes`). If an answer changes the design, run the
   architect again (step 2); it keeps the owner's answers. When the owner
   approves: `bd update <epic> --set-metadata design_approved=true`.
5. **Beads.** Never create child beads yourself unless the owner asks. Offer
   two ways: create them from the proposed list (each with acceptance criteria
   that name the contracts it must follow, `--parent <epic>`, and `blocks`
   dependencies in the listed order), or update existing children whose
   acceptance no longer matches the design (append the reason to their notes).
6. **Push** beads (run-bead's **Sync beads** push step).

## Rules

- Never edit code, never commit, never push code.
- Owner decisions go in the notes; the design is the architect's and is
  replaced on each run.
- Keep your own context small: do not read the code yourself; the architect does.
