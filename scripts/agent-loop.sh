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
# Every Gradle run the script makes itself (the gate) runs under Anthropic's
# sandbox runtime, srt, with the same limits as the agent: it executes build
# scripts the agent may have written. Install it once, pinned:
#   npm install -g @anthropic-ai/sandbox-runtime@0.0.83
#
# Usage:  scripts/agent-loop.sh [max_iterations]   (default 5)
#         scripts/agent-loop.sh settings           (print the generated agent and gate settings)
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
# A sandboxed `./gradlew` is only a client: it hands the build to a running
# daemon over localhost, and the build runs wherever that daemon was started.
# So agent builds get their own Gradle home (your Android Studio daemons live in
# ~/.gradle), the script never leaves a daemon of its own there (--no-daemon,
# kill_agent_daemons), and Kotlin compiles in-process, because Kotlin daemons
# are found through one directory shared by every Gradle home.
export GRADLE_USER_HOME="${AGENT_GRADLE_USER_HOME:-$HOME/.gradle-agent}"
KOTLIN_DAEMON_DIR="$HOME/Library/Application Support/kotlin"
GATE=(./gradlew --no-daemon :app:testDebugUnitTest assembleDebug lint)
LOG_DIR=".agent-logs"
AGENT_DIR="$ROOT/scripts/agent"

die() { echo "agent-loop: $*" >&2; exit 1; }

for tool in claude jq git; do command -v "$tool" >/dev/null || die "$tool not found"; done
command -v srt >/dev/null || die "srt not found (npm install -g @anthropic-ai/sandbox-runtime@0.0.83)"
if command -v timeout >/dev/null; then TIMEOUT_CMD=(timeout "$TASK_TIMEOUT")
elif command -v gtimeout >/dev/null; then TIMEOUT_CMD=(gtimeout "$TASK_TIMEOUT")
else die "timeout/gtimeout not found (brew install coreutils)"; fi

# Lives outside the repo, and the sandbox denies writes to it, so the agent
# can't loosen its own settings mid-session.
SETTINGS_DIR="$(mktemp -d)"
# The only writable temp dirs of the agent and the gate (separate, so the agent
# can't plant files the gate picks up). Java on macOS ignores $TMPDIR and asks
# the OS, so java.io.tmpdir is set too; srt and Claude Code's sandbox keep an
# inherited JAVA_TOOL_OPTIONS when they add their proxy agent to it.
AGENT_TMP="$(mktemp -d)"
GATE_TMP="$(mktemp -d)"
trap 'rm -rf "$SETTINGS_DIR" "$AGENT_TMP" "$GATE_TMP"' EXIT
SETTINGS="$SETTINGS_DIR/settings.json"
GATE_SETTINGS="$SETTINGS_DIR/gate-srt.json"

# The sandbox allows reads everywhere unless denied. Credentials, your own Gradle
# home, and the secrets of the other checkouts of this repo (a release keystore
# in ../wishlist/private, say) have no business in an agent build. This
# checkout's local.properties stays readable: the build reads it.
secret_paths() {
  printf '%s\n' "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.aws" "$HOME/.config/gcloud" "$HOME/.config/gh" \
    "$HOME/.netrc" "$HOME/.git-credentials" "$HOME/.gradle" "$HOME/.claude" "$HOME/.claude.json" \
    "$HOME/Library/Keychains" "$KOTLIN_DAEMON_DIR" "$ROOT/private"
  git worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r wt; do
    [[ "$wt" == "$ROOT" ]] || printf '%s\n' "$wt/private" "$wt/local.properties"
  done
}
SECRETS="$(secret_paths | jq -R . | jq -s .)"
DOMAINS='["dl.google.com", "maven.google.com", "repo.maven.apache.org", "repo1.maven.org",
  "plugins.gradle.org", "plugins-artifacts.gradle.org", "services.gradle.org",
  "downloads.gradle.org", "jitpack.io"]'
DENY_WRITE="$(jq -n --arg root "$ROOT" --arg settingsdir "$SETTINGS_DIR" --arg kotlin "$KOTLIN_DAEMON_DIR" \
  --arg props "$GRADLE_USER_HOME/gradle.properties" \
  '[$settingsdir, $props, $kotlin, "\($root)/.claude", "\($root)/scripts", "\($root)/.github", "\($root)/private"]')"
WRITE_CACHES="$(jq -n --arg gradle "$GRADLE_USER_HOME" --arg home "$HOME" \
  '[$gradle, "\($home)/.android", "\($home)/.kotlin", "\($home)/.m2"]')"

# Read from here by every build in the agent's Gradle home, and write-protected
# (DENY_WRITE) so the agent can't switch it back.
mkdir -p "$GRADLE_USER_HOME"
printf '%s\n' "# Written by scripts/agent-loop.sh: no Kotlin daemon, see KOTLIN_DAEMON_DIR there." \
  "kotlin.compiler.execution.strategy=in-process" > "$GRADLE_USER_HOME/gradle.properties"

jq -n \
  --arg root "$ROOT" \
  --arg gitdir "$(git rev-parse --path-format=absolute --git-common-dir)" \
  --arg gradle "$GRADLE_USER_HOME" \
  --arg tmp "$AGENT_TMP" \
  --arg guard "$AGENT_DIR/guard-bash.sh" \
  --argjson secrets "$SECRETS" \
  --argjson domains "$DOMAINS" \
  --argjson denywrite "$DENY_WRITE" \
  --argjson caches "$WRITE_CACHES" \
  '{
    env: { GRADLE_USER_HOME: $gradle, TMPDIR: $tmp, JAVA_TOOL_OPTIONS: "-Djava.io.tmpdir=\($tmp)" },
    permissions: {
      deny: ([
        "Edit(/\($root)/.claude/**)", "Edit(/\($root)/scripts/**)", "Edit(/\($root)/.github/**)",
        "Edit(/\($root)/private/**)", "Edit(/\($root)/local.properties)",
        "WebSearch"
      ] + [$secrets[] | "Read(/\(.))", "Read(/\(.)/**)"])
    },
    sandbox: {
      enabled: true,
      failIfUnavailable: true,
      autoAllowBashIfSandboxed: true,
      allowUnsandboxedCommands: false,
      network: { strictAllowlist: true, allowLocalBinding: true, allowedDomains: $domains },
      filesystem: { allowWrite: ([$gitdir, $tmp] + $caches), denyWrite: $denywrite, denyRead: $secrets }
    },
    hooks: {
      PreToolUse: [ { matcher: "Bash", hooks: [ { type: "command", command: $guard } ] } ]
    }
  }' > "$SETTINGS"

# The gate gets the agent's limits minus git: it only builds.
jq -n \
  --arg root "$ROOT" \
  --arg tmp "$GATE_TMP" \
  --argjson secrets "$SECRETS" \
  --argjson domains "$DOMAINS" \
  --argjson denywrite "$DENY_WRITE" \
  --argjson caches "$WRITE_CACHES" \
  '{
    network: { allowedDomains: $domains, deniedDomains: [], strictAllowlist: true, allowLocalBinding: true },
    filesystem: { allowWrite: ([$root, $tmp] + $caches), denyWrite: $denywrite, denyRead: $secrets }
  }' > "$GATE_SETTINGS"

if [[ "${1:-}" == settings ]]; then
  jq -n --slurpfile agent "$SETTINGS" --slurpfile gate "$GATE_SETTINGS" '{agent: $agent[0], gate_srt: $gate[0]}'
  exit 0
fi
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

# Matched on the classpath, so it catches every Gradle version's daemon (the
# agent may change the wrapper) and leaves daemons of your own Gradle home alone.
agent_daemons() { pgrep -f "${GRADLE_USER_HOME}/.*(GradleDaemon|KotlinCompileDaemon)" || true; }

kill_agent_daemons() {
  local pids n
  pids="$(agent_daemons)"
  [[ -n "$pids" ]] || return 0
  # shellcheck disable=SC2086
  kill $pids 2>/dev/null || true
  for ((n = 0; n < 20; n++)); do [[ -z "$(agent_daemons)" ]] && return 0; sleep 0.5; done
  # shellcheck disable=SC2086
  kill -9 $(agent_daemons) 2>/dev/null || true
  sleep 1
  [[ -z "$(agent_daemons)" ]] || die "can't stop the daemons in $GRADLE_USER_HOME: $(agent_daemons | tr '\n' ' ')"
}

run_gate() {
  local log="$1"
  echo "agent-loop: gate (srt): ${GATE[*]} (log: $log)"
  TMPDIR="$GATE_TMP" JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=$GATE_TMP" \
    srt --settings "$GATE_SETTINGS" -- "${GATE[@]}" >"$log" 2>&1 || die "gate failed, see $log"
  kill_agent_daemons
}

result_of() { jq -s 'map(select(.type == "result")) | last // {}' "$1"; }

# A red baseline would make every task fail for reasons it didn't cause. The
# first one also fills the agent's Gradle home (wrapper + deps), through the
# same network allowlist the agent gets.
[[ -z "$(git status --porcelain)" ]] || die "working tree is dirty; resolve it before (re)starting the loop"
kill_agent_daemons
run_gate "$LOG_DIR/$(date +%Y%m%d-%H%M%S)-baseline-gate.log"

for ((i = 1; i <= MAX_ITER; i++)); do
  [[ -e .agent-stop ]] && { rm -f .agent-stop; echo "agent-loop: stop file found, exiting"; exit 0; }
  [[ -z "$(git status --porcelain)" ]] || die "working tree is dirty; resolve it before (re)starting the loop"

  base="$(git rev-parse HEAD)"
  refs_before="$(other_refs)"
  stamp="$(date +%Y%m%d-%H%M%S)"
  log="$LOG_DIR/$stamp-iter$i.jsonl"
  echo "agent-loop: iteration $i/$MAX_ITER on '$branch' (follow: tail -f $log | jq -c 'select(.type==\"assistant\") | .message.content[]? | {type, name, text}')"

  kill_agent_daemons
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
  kill_agent_daemons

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
