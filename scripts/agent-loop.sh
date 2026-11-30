#!/usr/bin/env bash
# Autonomous backlog loop: each iteration starts a FRESH headless Claude Code
# session that processes exactly one BACKLOG.md task, following the
# .claude/skills/backlog-task protocol, and returns a typed result
# (scripts/agent/result-schema.json).
#
# The agent's word isn't trusted: after every iteration this script checks the
# result against git and BACKLOG.md, re-runs the gate itself, and (for DONE)
# has a second, read-only session review the diff. Any mismatch stops the loop.
#
# Usage:  scripts/agent-loop.sh [max_iterations]   (default 5)
#         scripts/agent-loop.sh settings           (print the generated agent settings)
# Graceful stop: touch .agent-stop   (checked between iterations)
#
# Env:
#   AGENT_MAX_TURNS         max agent turns per task (default 150)
#   AGENT_TASK_TIMEOUT      wall-clock limit per task (default 60m)
#   AGENT_BUDGET_USD        spend cap per task session (default 15)
#   AGENT_REVIEW_BUDGET_USD spend cap per review session (default 3)
#   AGENT_REVIEW=0          skip the reviewer session
#   AGENT_MODEL             optional model override for the task session
#   AGENT_GRADLE_USER_HOME  Gradle home for agent builds (default ~/.gradle-agent)
#   AGENT_ALLOW_MAIN=1      allow running on main/master (default: refuse)
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

MAX_TURNS="${AGENT_MAX_TURNS:-150}"
TASK_TIMEOUT="${AGENT_TASK_TIMEOUT:-60m}"
BUDGET="${AGENT_BUDGET_USD:-15}"
REVIEW_BUDGET="${AGENT_REVIEW_BUDGET_USD:-3}"
# A separate Gradle home keeps agent-written build logic away from your own
# caches and daemons: a daemon started outside the sandbox (e.g. by Android
# Studio) would otherwise run agent builds unsandboxed.
export GRADLE_USER_HOME="${AGENT_GRADLE_USER_HOME:-$HOME/.gradle-agent}"
GATE=(./gradlew :app:testDebugUnitTest assembleDebug lint)
LOG_DIR=".agent-logs"
AGENT_DIR="$ROOT/scripts/agent"

die() { echo "agent-loop: $*" >&2; exit 1; }

for tool in claude jq git; do command -v "$tool" >/dev/null || die "$tool not found"; done
if command -v timeout >/dev/null; then TIMEOUT_CMD=(timeout "$TASK_TIMEOUT")
elif command -v gtimeout >/dev/null; then TIMEOUT_CMD=(gtimeout "$TASK_TIMEOUT")
else die "timeout/gtimeout not found (brew install coreutils)"; fi

# Lives outside the repo, and the sandbox denies writes to it, so the agent
# can't loosen its own settings mid-session.
SETTINGS_DIR="$(mktemp -d)"
trap 'rm -rf "$SETTINGS_DIR"' EXIT
SETTINGS="$SETTINGS_DIR/settings.json"

jq -n \
  --arg root "$ROOT" \
  --arg gitdir "$(git rev-parse --path-format=absolute --git-common-dir)" \
  --arg gradle "$GRADLE_USER_HOME" \
  --arg settingsdir "$SETTINGS_DIR" \
  --arg guard "$AGENT_DIR/guard-bash.sh" \
  '{
    env: { GRADLE_USER_HOME: $gradle },
    permissions: {
      deny: [
        "Edit(/\($root)/.claude/**)", "Edit(/\($root)/scripts/**)", "Edit(/\($root)/.github/**)",
        "Edit(/\($root)/private/**)", "Read(/\($root)/private/**)", "Edit(/\($root)/local.properties)",
        "WebSearch"
      ]
    },
    sandbox: {
      enabled: true,
      failIfUnavailable: true,
      autoAllowBashIfSandboxed: true,
      allowUnsandboxedCommands: false,
      network: {
        strictAllowlist: true,
        allowLocalBinding: true,
        allowedDomains: [
          "dl.google.com", "maven.google.com", "repo.maven.apache.org", "repo1.maven.org",
          "plugins.gradle.org", "plugins-artifacts.gradle.org", "services.gradle.org",
          "downloads.gradle.org", "jitpack.io"
        ]
      },
      filesystem: {
        allowWrite: [$gitdir, $gradle, "~/.android", "~/.kotlin", "~/.m2"],
        denyWrite: [$settingsdir, "\($root)/.claude", "\($root)/scripts", "\($root)/.github", "\($root)/private"],
        denyRead: ["\($root)/private"]
      }
    },
    hooks: {
      PreToolUse: [ { matcher: "Bash", hooks: [ { type: "command", command: $guard } ] } ]
    }
  }' > "$SETTINGS"

if [[ "${1:-}" == settings ]]; then cat "$SETTINGS"; exit 0; fi
MAX_ITER="${1:-5}"
[[ "$MAX_ITER" =~ ^[0-9]+$ ]] || die "usage: scripts/agent-loop.sh [max_iterations] | settings"

[[ -f BACKLOG.md ]] || die "BACKLOG.md not found"
branch="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$branch" =~ ^(main|master|HEAD)$ && "${AGENT_ALLOW_MAIN:-0}" != 1 ]]; then
  die "refusing to run on '$branch'. Create a work branch first (git checkout -b agent/backlog), or set AGENT_ALLOW_MAIN=1"
fi
mkdir -p "$LOG_DIR"

task_field() {  # task_field <ID> <Field>  -> value of "- Field: value" inside that task's block
  awk -v id="$1" -v f="$2" '
    $0 ~ "^### \\[" id "\\]" { in_task = 1; next }
    in_task && /^### / { exit }
    in_task && index($0, "- " f ": ") == 1 { print substr($0, length(f) + 5); exit }
  ' BACKLOG.md
}

task_section() { awk '/^## Task$/ { in_task = 1; next } in_task && /^## / { exit } in_task'; }

other_refs() { git for-each-ref --format='%(refname) %(objectname)' | grep -v "^refs/heads/$branch " || true; }

run_gate() {
  local log="$1"
  echo "agent-loop: gate: ${GATE[*]} (log: $log)"
  "${GATE[@]}" >"$log" 2>&1 || die "gate failed, see $log"
}

result_of() { jq -s 'map(select(.type == "result")) | last // {}' "$1"; }

# A red baseline would make every task fail for reasons it didn't cause. This
# also warms the agent's Gradle home outside the sandbox (wrapper + deps).
[[ -z "$(git status --porcelain)" ]] || die "working tree is dirty; resolve it before (re)starting the loop"
run_gate "$LOG_DIR/$(date +%Y%m%d-%H%M%S)-baseline-gate.log"

for ((i = 1; i <= MAX_ITER; i++)); do
  [[ -e .agent-stop ]] && { rm -f .agent-stop; echo "agent-loop: stop file found, exiting"; exit 0; }
  [[ -z "$(git status --porcelain)" ]] || die "working tree is dirty; resolve it before (re)starting the loop"

  base="$(git rev-parse HEAD)"
  refs_before="$(other_refs)"
  stamp="$(date +%Y%m%d-%H%M%S)"
  log="$LOG_DIR/$stamp-iter$i.jsonl"
  echo "agent-loop: iteration $i/$MAX_ITER on '$branch' (follow: tail -f $log | jq -c 'select(.type==\"assistant\") | .message.content[]? | {type, name, text}')"

  set +e
  "${TIMEOUT_CMD[@]}" claude -p "/backlog-task" \
      --settings "$SETTINGS" \
      --permission-mode acceptEdits \
      --max-turns "$MAX_TURNS" \
      --max-budget-usd "$BUDGET" \
      --output-format stream-json --verbose \
      --json-schema "$(cat "$AGENT_DIR/result-schema.json")" \
      ${AGENT_MODEL:+--model "$AGENT_MODEL"} \
      </dev/null >"$log" 2>"$log.stderr"
  rc=$?
  set -e

  res="$(result_of "$log")"
  echo "agent-loop: exit=$rc subtype=$(jq -r '.subtype // "none"' <<<"$res") cost=\$$(jq -r '.total_cost_usd // 0' <<<"$res") turns=$(jq -r '.num_turns // 0' <<<"$res") session=$(jq -r '.session_id // "?"' <<<"$res")"
  [[ $rc -eq 124 ]] && die "task timed out after $TASK_TIMEOUT. Inspect $log and git status"
  # Not `.is_error // true`: jq's `//` also replaces an explicit false.
  [[ "$(jq -r '.is_error == false' <<<"$res")" == true ]] || die "session ended with an error (exit $rc). Inspect $log, $log.stderr and git status"

  status="$(jq -r '.structured_output.status // empty' <<<"$res")"
  id="$(jq -r '.structured_output.task_id // empty' <<<"$res")"
  echo "agent-loop: result: ${status:-<none>} ${id} - $(jq -r '.structured_output.summary // ""' <<<"$res")"

  [[ "$(other_refs)" == "$refs_before" ]] || die "refs other than '$branch' changed during the session; inspect 'git for-each-ref'"

  case "$status" in
    NO_TASKS) echo "agent-loop: backlog has no ready tasks"; exit 0 ;;
    DONE | BLOCKED) ;;
    *) die "iteration ended without a valid result (${status:-none}). Inspect $log and git status" ;;
  esac

  [[ "$id" =~ ^[A-Z]+-[0-9]+$ ]] || die "invalid task id '$id'"
  [[ -z "$(git status --porcelain)" ]] || die "agent reported $status $id but left uncommitted changes"
  [[ "$(git rev-parse HEAD)" != "$base" ]] || die "agent reported $status $id but made no commit"

  expected="$(tr '[:upper:]' '[:lower:]' <<<"$status")"
  actual="$(task_field "$id" Status)"
  [[ "$actual" == "$expected" ]] || die "agent reported $status but BACKLOG.md says $id is '${actual:-missing}'"

  # The agent may flip Status/Blocker lines and append proposed tasks, nothing else.
  # Rewriting a task's text (e.g. relaxing its Acceptance list) shows up as a removed line.
  bad_removals="$(git diff "$base"..HEAD -- BACKLOG.md | grep -E '^-[^-]' | grep -vE '^-- (Status|Blocker): ' || true)"
  [[ -z "$bad_removals" ]] || die "agent changed task text in BACKLOG.md (not just Status/Blocker):"$'\n'"$bad_removals"
  # Task text lives in the "## Task" section of backlog/<ID>.md; the agent writes
  # the rest of those files, so compare just that section for every existing file.
  while IFS= read -r f; do
    [[ "$(git show "$base:$f" | task_section)" == "$(git show "HEAD:$f" 2>/dev/null | task_section)" ]] \
      || die "agent changed or removed the '## Task' section of $f"
  done < <(git diff --name-only --no-renames --diff-filter=MD "$base"..HEAD -- 'backlog/*.md')
  bad_new_status="$(git diff "$base"..HEAD -- BACKLOG.md | grep -E '^\+- Status: ' | grep -vE "^\+- Status: (in-progress|$expected|proposed)$" || true)"
  [[ -z "$bad_new_status" ]] || die "unexpected Status lines added to BACKLOG.md:"$'\n'"$bad_new_status"

  if [[ "$status" == BLOCKED ]]; then
    stray="$(git diff --name-only "$base"..HEAD | grep -vE '^(BACKLOG\.md|backlog/)' || true)"
    [[ -z "$stray" ]] || die "agent reported BLOCKED but committed code changes:"$'\n'"$stray"
    echo "agent-loop: $id blocked, see backlog/$id.md"
    continue
  fi

  deleted_tests="$(git diff --diff-filter=D --name-only "$base"..HEAD -- app/src/test app/src/androidTest)"
  [[ -z "$deleted_tests" ]] || die "agent deleted test files:"$'\n'"$deleted_tests"
  ignored="$(git diff "$base"..HEAD -- app/src/test app/src/androidTest | grep -E '^\+.*@(Ignore|Disabled)\b' || true)"
  [[ -z "$ignored" ]] || die "agent added @Ignore/@Disabled to tests:"$'\n'"$ignored"

  # Runs outside the sandbox, on agent-written build scripts. The checks above
  # and the reviewer run first; CI is the fully isolated version of this gate.
  run_gate "$LOG_DIR/$stamp-iter$i-gate.log"

  if [[ "${AGENT_REVIEW:-1}" != 0 ]]; then
    review_log="$LOG_DIR/$stamp-iter$i-review.json"
    echo "agent-loop: reviewing $id ($base..HEAD)"
    {
      sed -e "s/{{TASK_ID}}/$id/g" -e "s/{{BASE}}/$base/g" "$AGENT_DIR/review-prompt.md"
      printf '\n\n## git log %s..HEAD\n\n' "$base"; git log --stat "$base"..HEAD
      printf '\n\n## git diff %s..HEAD\n\n```diff\n' "$base"; git diff "$base"..HEAD; printf '```\n'
    } | "${TIMEOUT_CMD[@]}" claude -p \
          --tools "Read,Grep,Glob" \
          --max-budget-usd "$REVIEW_BUDGET" \
          --output-format json \
          --json-schema "$(cat "$AGENT_DIR/review-schema.json")" \
          --no-session-persistence \
          >"$review_log" 2>"$review_log.stderr" || die "review session failed, see $review_log.stderr"
    verdict="$(jq -r '.structured_output.verdict // empty' "$review_log")"
    echo "agent-loop: review verdict: ${verdict:-<none>}"
    [[ "$verdict" == APPROVE ]] || die "reviewer did not approve $id (commit kept). Findings:"$'\n'"$(jq -r '.structured_output.findings[]? | "- \(.file):\(.line // "?") \(.problem)"' "$review_log")"
  fi

  echo "agent-loop: $id done and verified"
done

echo "agent-loop: reached max iterations ($MAX_ITER)"
