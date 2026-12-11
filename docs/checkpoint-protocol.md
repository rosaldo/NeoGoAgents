# Checkpoint Protocol

Agent work gets cut off mid-task: a usage quota runs out, a session crashes or is
closed. The checkpoint protocol makes every plan resumable from disk alone, with no
chat history.

## Who owns it

- **Planners own the protocol.** The agents that write plans or task lists carry it,
  so every plan they produce is born with checkpoint steps. The list lives in
  `TARGETS` inside `scripts/sync-checkpoint-protocol.py`.
- **The Maestro enforces it.** It does not own the text: every handoff carries the
  plan's checkpoint steps, and the Maestro checks they were followed (see
  `agents/specialized/agents-orchestrator.reference.md`).
  The planner names it cites are written there by the same sync script
  (`neogo-checkpoint-planners` markers), never by hand.
- **Plan extenders keep it.** UX Architect adds tasks to existing plans and gives
  each one the plan's Checkpoint line.

## Stop flag

The stop flag is a plain file. Default path: `/var/tmp/neogo-checkpoint-now`
(survives a reboot of `/tmp`-on-tmpfs systems and is visible to every session on the
machine). A plan may name another path in its header; the agents use the path the
plan names. Creating the file asks every running agent to commit and stop at its
next step boundary; deleting it lets work resume.

## Single source

The block below is copied verbatim into each planner agent between the
`neogo-checkpoint-protocol` markers. Edit it here only, then run:

```bash
uvx python scripts/sync-checkpoint-protocol.py          # write the block into the planners
uvx python scripts/sync-checkpoint-protocol.py --check  # read-only drift check (gate + CI)
```

<!-- BEGIN neogo-checkpoint-protocol -->
## 💾 Checkpoint Protocol (built into every plan you write)
Work gets cut off mid-task (quota, crash, closed session). Every plan or task list you write must let a fresh session resume from disk alone. State the progress-file path and the stop-flag path in the plan header, and give every task a **Checkpoint** line that applies these rules:
1. **Commit work in progress** after each finished step and before any long-running command (test suite, gate, full build). Local commit with a normal conventional message; no push.
2. **One progress file per front or task group**: a table `item | state | commit | exact next step`, updated with every commit.
3. **Check the stop flag before each step**: the file the plan names, default `/var/tmp/neogo-checkpoint-now`. If it exists, commit the partial work, update the progress file and stop with status BLOCKED.
4. **Resume** = the worktree's git log plus the progress file, never chat history.

A plan without these steps is incomplete; the orchestrator returns it.
<!-- END neogo-checkpoint-protocol -->
