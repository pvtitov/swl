# Backlog

[`BACKLOG.md`](../BACKLOG.md) is the task queue. It is worked by the autonomous loop
(`scripts/agent-loop.sh`, which runs `/backlog-task` once per task in a fresh session). The
protocol is in `.claude/skills/backlog-task/SKILL.md`.

## Files

- `BACKLOG.md` holds only the index: one entry per task with its title, status, assignee,
  dependencies and blocker. The task ID links to the task's file.
- `backlog/<ID>.md` is the task's file. Its `## Task` section is the task as the human wrote
  it: description and Acceptance list. Below it the agent records its work (triage, plan,
  DoD, implementation notes, verification log, blocker), following
  [`_TEMPLATE.md`](_TEMPLATE.md).
- `backlog/<ID>-*.txt`, `backlog/<ID>.patch` and similar are evidence and saved work that a
  task's file refers to.

## Rules

- Tasks run **top to bottom**. To change priority, reorder them in `BACKLOG.md`.
- Every `BACKLOG.md` entry is a `### [<ID>](backlog/<ID>.md): <title>` heading followed by
  these fields:
  - `Status`: `proposed` (needs human approval) | `todo` | `in-progress` | `blocked` | `done`
  - `Assignee`: `agent` | `human`. The agent only picks `todo` + `agent` tasks.
  - `Depends on`: task IDs that must be `done` first, or `-`
  - `Blocker`: only while blocked, a link to `backlog/<ID>.md`
- **To add a task:** add the entry to `BACKLOG.md` and create `backlog/<ID>.md` with a
  `# <ID>: <title>` heading, the `Backlog entry:` line and a `## Task` section.
- **To unblock a task:** answer the questions in the *Blocker* section of its
  `backlog/<ID>.md`, edit its `## Task` section if needed, and set `Status: todo` again.
- The agent may add new tasks only with `Status: proposed`.
- The agent never edits a `## Task` section, including its own task's. The loop rejects any
  commit that changes the `## Task` section of an existing `backlog/<ID>.md`, or any line in
  `BACKLOG.md` other than `Status`/`Blocker`.
