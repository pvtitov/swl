---
name: backlog-task
description: Run one Jira backlog task, handed over by scripts/agent-loop.sh as a task directory, through the mandatory stages (triage → plan → definition of done → implement → verify & commit). Invoked by the loop as `/backlog-task <task dir>`; to work the backlog interactively, run `scripts/agent-loop.sh 1` instead.
---

# Backlog task protocol

You process **exactly one** task per invocation, then stop. The backlog lives in
Jira, but you have no Jira access: `scripts/agent-loop.sh` picked the task, moved
it to In Progress, and wrote it to the task directory given as this skill's
argument. When you finish, the loop checks your work and, if it holds up, posts
your report to the issue and moves it. The next task gets a fresh session.

If no task directory was given, or it has no `task.md`, finish with result
`ABORT` and tell the user to run `scripts/agent-loop.sh` (see **Result**).

## The task directory

- `task.md` (read it first): the issue key and title, its labels, its
  **description** (the task as the human wrote it, with its Acceptance list), and
  its **comments**, oldest first. Jira stores text as wiki markup (`h2.`,
  `{code}`, `*bold*`, `||table||`). Comments hold reports of earlier attempts and
  the human's answers to them.
- `previous/`: `.patch` files attached to the issue by earlier attempts, if any.
- `report.md`: **you write this.** It becomes a comment on the issue, so write it
  in Jira wiki markup, using the template below.
- `attach/`: put files here that the human should see (a saved patch,
  screenshots, logs too long for the report). The loop attaches them to the
  issue. Names may only use `A-Z a-z 0-9 . _ -`; at most 20 files of 10 MB each.

Also read `CLAUDE.md` before you start.

### Report template (`report.md`)

```
h2. Triage
* Clear: yes/no. <why>
* Enough information: yes/no. <why>
* Environment: yes/no. <probe command and result>
* Safe: yes/no. <why>

h2. Plan
# ...

h2. Definition of Done
* (/) {{<command>}}: <expected result>     <- (/) passed, (x) failed, (?) not run yet
* (?) {{./gradlew :app:testDebugUnitTest assembleDebug lint}} exits 0 (global gate)

h2. Implementation notes
<deviations from the plan and decisions made>

h2. Verification
||Command||Result||
|{{...}}|...|

h2. Blocker
<only if blocked/failed: what is missing or failing, what was tried, and the concrete questions or actions for the human>
```

Write every stage's outcome into `report.md` **as you go**, not at the end.

## Stage 0: Start

1. Run `git status --porcelain`. If the working tree is dirty, **stop
   immediately** and finish with result `ABORT`. Never build on top of changes
   you don't own.
2. Read `task.md`. **Re-run of a previously blocked task:** if the comments
   hold an earlier agent report with a *Blocker*, the human's answer is in the
   later comments and in the description as it is now (the human may edit it to
   unblock). Start `report.md` with `h1. Attempt <n>`, where `<n>` counts the
   earlier agent reports plus one. If `previous/` holds a patch, start from it
   (`git apply`) when it still fits the updated task.

## Stage 1: Triage (clear? enough info? safe?)

Answer each question in the report's *Triage* section:

- **Clear:** is there exactly one reasonable interpretation of the task? If
  two interpretations would produce materially different results, the answer
  is no.
- **Enough information:** do you have everything you need, including
  credentials, design decisions, versions, and access to external resources?
- **Environment:** can you actually run the checks the DoD needs (JDK,
  Android SDK, `./gradlew`)? Run a quick probe; don't assume.
- **Safe:** the task must NOT require any of these:
  - touching `private/`, `local.properties`, signing configs, keys, or secrets;
  - `git push`, rewriting history, or changing branches other than the current one;
  - publishing anything (Play Store, JitPack, Drive) or calling production
    Google APIs;
  - deleting or migrating user data, or changing the on-Drive file format
    (`wishlist_2.awl`) in a way that isn't backward compatible;
  - weakening, deleting, or `@Ignore`-ing tests to make checks pass;
  - changing this skill, `scripts/`, `.github/` or `.claude/settings.json`.

If any answer is "no", go to **Blocked exit**.

## Stage 2: Plan

Write a numbered, step-by-step plan into the report. Rules:

- Do **only** what the task asks. No opportunistic refactors, renames,
  formatting sweeps, dependency bumps, or "while I'm here" fixes.
- If you notice other worthwhile work, propose it as a new task: add it to
  `proposed_tasks` in your result (a title, and a description in wiki markup
  with an Acceptance list). The loop files it as a `proposed` issue for the
  human to approve. Do not do it.
- Name the files you expect to touch. If the plan grows far beyond what the
  task implies, treat that as "unclear" and go to **Blocked exit**.

## Stage 3: Definition of Done

Write a checklist in which **every item can be objectively verified** by a
command and its expected result (exit code, test name passing, grep finding
or not finding a pattern). For example:

- `./gradlew :app:testDebugUnitTest` exits 0
- `./gradlew assembleDebug` exits 0
- `grep -rn "implementation '" app/build.gradle` finds nothing

The DoD must cover the original task's intent, no more and no less. If the
task carries its own *Acceptance* list, include all of it. Where the task asks
for evidence "in the artefact", that means your report (or a file in
`attach/` that the report names). The **global gate** always applies on top:

```
./gradlew :app:testDebugUnitTest assembleDebug lint
```

The loop re-runs this gate itself after you report `DONE`, then has a
separate reviewer session check your diff against the task and your report.
Reporting `DONE` without a passing gate only stops the loop.

If behaviour must be preserved and no test covers it, add a focused test
first (at the data-source/ViewModel level, following `AwlViewModelTests`) and
make it part of the DoD.

Scratch output you need for a check (dependency trees to diff, logs) goes to
`$TMPDIR`, not the repo. Nothing but the change itself is committed.

## Stage 4: Implement

Follow the plan. If you must deviate, update the plan in the report first
and say why. Keep the diff minimal.

## Stage 5: Verify and commit

1. Run every DoD command. Record each command and its result in the
   report's *Verification* section.
2. If something fails, fix it and re-run. You get **at most 3 fix attempts**
   in total. After that, go to **Failure exit**.
3. When everything passes:
   - stage only the files you changed: `git add <paths>`. Never use `git add -A`
     and never stage `private/` or `*.properties`;
   - commit with the message `<KEY>: <issue title>` (the loop rejects commits
     whose subject doesn't start with `<KEY>: `) and a body that summarises the
     change;
   - finish with result `DONE`.

## Blocked exit (stage 1 or 2 found a problem)

1. In the report's *Blocker* section, write precisely what is missing or
   unsafe, and the **concrete questions/actions for the human** that would
   unblock it.
2. Make **no commit**: the loop rejects a `BLOCKED` result that moved `HEAD`.
3. Finish with result `BLOCKED`. The loop posts your report, labels the issue
   `blocked` and moves it back to To Do.

## Failure exit (stage 4/5 could not reach the DoD)

1. Save your work for the human. Run `git add -N <each new file you created>`,
   then `git diff -- <your code paths> > <task dir>/attach/<KEY>.patch`.
2. Revert your code changes:
   `git restore --source=HEAD --staged --worktree -- <your code paths>`.
   This also removes the intent-to-add new files. `git status --porcelain`
   must be empty afterwards.
3. In the report's *Blocker* section, record what failed, the exact error
   output (trimmed), what you tried, and your best hypothesis.
4. Finish with result `BLOCKED` (no commit).

## Hard rules

- One task per invocation. Never start a second task.
- Never report `DONE` unless every DoD item passed in this session.
- In the loop, Bash runs in a sandbox (network limited to Google/Maven/Gradle
  hosts; no writes to `.claude/`, `scripts/`, `.github/`, `private/`; no reads
  of credentials, `~/.gradle` or other checkouts' secrets; Kotlin compiles
  in-process, without a daemon), and a
  hook blocks bulk `git add`, history-changing git commands, `find -exec`
  and recursive `rm`. If one blocks you, don't work around it: treat it as a
  blocker.

## Result

Finish with the result: `status` (`DONE` | `BLOCKED` | `ABORT`), `task_id`
(the issue key from `task.md`), a one-line `summary`, and `proposed_tasks`
(empty if none). The loop enforces this as structured output.
