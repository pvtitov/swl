---
name: backlog-task
description: Take the next ready task from BACKLOG.md and run it through the mandatory stages (triage → plan → definition of done → implement → verify & commit). Use when asked to "work the backlog", "take the next task", or when invoked by scripts/agent-loop.sh.
---

# Backlog task protocol

You process **exactly one** task per invocation, then stop. The outer loop
(`scripts/agent-loop.sh`) starts a fresh session for the next task, so you
start with a clean context every time.

Read `BACKLOG.md` (format and rules are at its top) and `CLAUDE.md` first.

## Stage 0: Pick the task

1. Run `git status --porcelain`. If the working tree is dirty, **stop
   immediately** and print `LOOP_RESULT: ABORT dirty working tree`. Never
   build on top of changes you don't own.
2. Choose the **first** task in `BACKLOG.md`, from top to bottom, with
   `Status: todo` and `Assignee: agent` whose every `Depends on` task is `done`.
3. If no such task exists, print `LOOP_RESULT: NO_TASKS` and stop.
4. Set the task to `Status: in-progress` and create its artefact file
   `backlog/<ID>.md` from `backlog/_TEMPLATE.md`. From here on, write every
   stage's outcome into that file **as you go**, not at the end.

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
- If you notice other worthwhile work, add it to `BACKLOG.md` as a new task
  with `Status: proposed` (a human promotes it to `todo`). Do not do it.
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
./gradlew :app:testDebugUnitTest assembleDebug
```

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
   - print `LOOP_RESULT: DONE <ID>`.

## Blocked exit (stage 1 or 2 found a problem)

1. In the artefact's *Blocker* section, write precisely what is missing or
   unsafe, and the **concrete questions/actions for the human** that would
   unblock it.
2. In `BACKLOG.md`, set `Status: blocked` and
   `Blocker: [backlog/<ID>.md](backlog/<ID>.md)`.
3. Commit only `BACKLOG.md` and `backlog/<ID>.md` with the message
   `<ID>: blocked - <one-line reason>`.
4. Print `LOOP_RESULT: BLOCKED <ID>`.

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
- Always end your final message with exactly one `LOOP_RESULT:` line.
