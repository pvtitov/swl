---
name: backlog-task
description: Take the next ready task from BACKLOG.md and run it through the mandatory stages (triage → plan → definition of done → implement → verify & commit). Use when asked to "work the backlog", "take the next task", or when invoked by scripts/agent-loop.sh.
---

# Backlog task protocol

You process **exactly one** task per invocation, then stop. The outer loop
(`scripts/agent-loop.sh`) starts a fresh session for the next task, so you
start with a clean context every time.

Read `backlog/README.md` (backlog format and rules), `BACKLOG.md` (the task index) and
`CLAUDE.md` first. A task's description and Acceptance list are the `## Task` section of
`backlog/<ID>.md`.

## Stage 0: Pick the task

1. Run `git status --porcelain`. If the working tree is dirty, **stop
   immediately** and finish with result `ABORT` (see **Result**). Never
   build on top of changes you don't own.
2. Choose the **first** task in `BACKLOG.md`, from top to bottom, with
   `Status: todo` and `Assignee: agent` whose every `Depends on` task is `done`.
3. If no such task exists, finish with result `NO_TASKS` and stop.
4. Set the task to `Status: in-progress` in `BACKLOG.md` and read its
   `## Task` section in `backlog/<ID>.md`. Below that section, add the
   remaining sections of `backlog/_TEMPLATE.md` (*Triage* onwards). From here
   on, write every stage's outcome into that file **as you go**, not at the
   end. Never edit the `## Task` section.
5. **Re-run of a previously blocked task:** if `backlog/<ID>.md` already has
   a *Triage* section, don't overwrite it. Read its *Blocker* section and its
   `## Task` section: the human's answer is the task text as it is now (the
   human edits the description/Acceptance to unblock it). Append a
   `## Attempt <n>` heading and redo every stage below under it. If
   `backlog/<ID>.patch` exists, start from it (`git apply`) when it still fits
   the updated task, and delete the patch file in your commit once its work
   is committed.

## Stage 1: Triage (clear? enough info? safe?)

Answer each question in the artefact's *Triage* section:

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
  - changing this skill, `scripts/agent-loop.sh`, or `.claude/settings.json`.

If any answer is "no", go to **Blocked exit**.

## Stage 2: Plan

Write a numbered, step-by-step plan into the artefact. Rules:

- Do **only** what the task asks. No opportunistic refactors, renames,
  formatting sweeps, dependency bumps, or "while I'm here" fixes.
- If you notice other worthwhile work, propose it as a new task (a human
  promotes it to `todo`). Do not do it. Use the next free ID: append its entry
  to `BACKLOG.md` with `Status: proposed`, and create `backlog/<ID>.md` with
  the heading, the `Backlog entry:` line and a `## Task` section holding the
  description and Acceptance list (see `backlog/README.md`).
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
task carries its own *Acceptance* list, include all of it. The **global gate**
always applies on top:

```
./gradlew :app:testDebugUnitTest assembleDebug lint
```

The loop re-runs this gate itself after you report `DONE`, then has a
separate reviewer session check your diff against the task. Reporting `DONE`
without a passing gate only stops the loop.

If behaviour must be preserved and no test covers it, add a focused test
first (at the data-source/ViewModel level, following `AwlViewModelTests`) and
make it part of the DoD.

## Stage 4: Implement

Follow the plan. If you must deviate, update the plan in the artefact first
and say why. Keep the diff minimal.

## Stage 5: Verify and commit

1. Run every DoD command. Record each command and its result in the
   artefact's *Verification* section.
2. If something fails, fix it and re-run. You get **at most 3 fix attempts**
   in total. After that, go to **Failure exit**.
3. When everything passes:
   - set the task to `Status: done` in `BACKLOG.md`;
   - stage only the files you changed: `git add <paths>`. Never use `git add -A`
     and never stage `private/` or `*.properties`;
   - commit with the message `<ID>: <task title>`, a body that summarises
     the change, and a pointer to `backlog/<ID>.md`;
   - finish with result `DONE`.

## Blocked exit (stage 1 or 2 found a problem)

1. In the artefact's *Blocker* section, write precisely what is missing or
   unsafe, and the **concrete questions/actions for the human** that would
   unblock it.
2. In `BACKLOG.md`, set `Status: blocked` and
   `Blocker: [backlog/<ID>.md](backlog/<ID>.md)`.
3. Commit only `BACKLOG.md` and `backlog/<ID>.md` with the message
   `<ID>: blocked - <one-line reason>`.
4. Finish with result `BLOCKED`.

## Failure exit (stage 4/5 could not reach the DoD)

1. Save your work for the human. Run `git add -N <each new file you created>`,
   then `git diff -- <your code paths> > backlog/<ID>.patch`. Don't include
   `BACKLOG.md` or `backlog/` in the patch.
2. Revert only your own code changes:
   `git restore --source=HEAD --staged --worktree -- <your code paths>`.
   This also removes the intent-to-add new files. Leave the backlog files.
3. In the artefact's *Blocker* section, record what failed, the exact error
   output (trimmed), what you tried, and your best hypothesis.
4. Then continue as in **Blocked exit**, steps 2–4, committing the `.patch`
   file too.

## Hard rules

- One task per invocation. Never start a second task.
- Never mark a task `done` unless every DoD item passed in this session.
- Never edit another task's status, except to add `proposed` tasks.
- Don't edit a task's description or Acceptance text (the `## Task` section
  of `backlog/<ID>.md`), including your own task's, or its `BACKLOG.md` entry
  other than the `Status`/`Blocker` lines. The loop rejects any change to an
  existing `## Task` section and any other removed line in `BACKLOG.md`.
- In the loop, Bash runs in a sandbox (network limited to Google/Maven/Gradle
  hosts; no writes to `.claude/`, `scripts/`, `.github/`, `private/`; no reads
  of credentials, `~/.gradle` or other checkouts' secrets; Kotlin compiles
  in-process, without a daemon), and a
  hook blocks bulk `git add`, history-changing git commands, `find -exec`
  and recursive `rm`. If one blocks you, don't work around it: treat it as a
  blocker.

## Result

Finish with the result: `status` (`DONE` | `BLOCKED` | `NO_TASKS` | `ABORT`),
`task_id`, and a one-line `summary`. Under `scripts/agent-loop.sh` this is
enforced as structured output. When run interactively, end your final
message with exactly one line `LOOP_RESULT: <STATUS> <ID> <summary>`.
