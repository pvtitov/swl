#!/usr/bin/env bash
# Autonomous backlog loop: each iteration starts a FRESH headless Claude Code
# session that processes exactly one BACKLOG.md task, following the
# .claude/skills/backlog-task protocol, and ends with a LOOP_RESULT line.
#
# Usage:  scripts/agent-loop.sh [max_iterations]        (default 5)
# Graceful stop: touch .agent-stop   (checked between iterations)
#
# Env:
#   AGENT_PERMISSION_MODE  acceptEdits (default) | bypassPermissions (only inside a disposable sandbox)
#   AGENT_MAX_TURNS        max agent turns per task (default 150)
#   AGENT_TASK_TIMEOUT     wall-clock limit per task, e.g. 60m (default 60m; needs `timeout`/`gtimeout`)
#   AGENT_MODEL            optional model override passed to `claude --model`
#   AGENT_ALLOW_MAIN=1     allow running on main/master (default: refuse)
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

MAX_ITER="${1:-5}"
MODE="${AGENT_PERMISSION_MODE:-acceptEdits}"
MAX_TURNS="${AGENT_MAX_TURNS:-150}"
TASK_TIMEOUT="${AGENT_TASK_TIMEOUT:-60m}"
LOG_DIR=".agent-logs"
mkdir -p "$LOG_DIR"

die() { echo "agent-loop: $*" >&2; exit 1; }

command -v claude >/dev/null || die "claude CLI not found"
[[ -f BACKLOG.md ]] || die "BACKLOG.md not found"

branch="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$branch" =~ ^(main|master|HEAD)$ && "${AGENT_ALLOW_MAIN:-0}" != 1 ]]; then
  die "refusing to run on '$branch'. Create a work branch first (git checkout -b agent/backlog), or set AGENT_ALLOW_MAIN=1"
fi

TIMEOUT_CMD=()
if command -v timeout >/dev/null; then TIMEOUT_CMD=(timeout "$TASK_TIMEOUT")
elif command -v gtimeout >/dev/null; then TIMEOUT_CMD=(gtimeout "$TASK_TIMEOUT")
else echo "agent-loop: warning: no timeout/gtimeout found (brew install coreutils); AGENT_TASK_TIMEOUT is ignored" >&2; fi

MODEL_ARGS=()
[[ -n "${AGENT_MODEL:-}" ]] && MODEL_ARGS=(--model "$AGENT_MODEL")

for ((i = 1; i <= MAX_ITER; i++)); do
  [[ -e .agent-stop ]] && { rm -f .agent-stop; echo "agent-loop: stop file found, exiting"; exit 0; }
  [[ -z "$(git status --porcelain)" ]] || die "working tree is dirty; resolve it before (re)starting the loop"

  head_before="$(git rev-parse HEAD)"
  log="$LOG_DIR/$(date +%Y%m%d-%H%M%S)-iter$i.log"
  echo "agent-loop: iteration $i/$MAX_ITER on '$branch' (log: $log)"

  set +e
  # ${arr[@]+"${arr[@]}"}: macOS bash 3.2 treats expanding an empty array as unbound under `set -u`.
  ${TIMEOUT_CMD[@]+"${TIMEOUT_CMD[@]}"} claude -p "/backlog-task" \
      --permission-mode "$MODE" \
      --max-turns "$MAX_TURNS" \
      --disallowedTools "Edit(./.claude/**)" "Write(./.claude/**)" "Edit(./scripts/agent-loop.sh)" "Write(./scripts/agent-loop.sh)" \
      ${MODEL_ARGS[@]+"${MODEL_ARGS[@]}"} 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  set -e

  result="$(grep -Eo 'LOOP_RESULT: [A-Z_]+( .*)?' "$log" | tail -1 || true)"
  echo "agent-loop: exit=$rc ${result:-<no LOOP_RESULT>}"

  case "$result" in
    "LOOP_RESULT: NO_TASKS"*) echo "agent-loop: backlog has no ready tasks"; exit 0 ;;
    "LOOP_RESULT: DONE"* | "LOOP_RESULT: BLOCKED"*)
      [[ -z "$(git status --porcelain)" ]] || die "agent reported '$result' but left uncommitted changes"
      [[ "$(git rev-parse HEAD)" != "$head_before" ]] || die "agent reported '$result' but made no commit"
      ;;
    *) die "iteration ended without a valid result (exit $rc). Inspect $log and git status" ;;
  esac
done

echo "agent-loop: reached max iterations ($MAX_ITER)"
