#!/usr/bin/env bash
# Autonomous backlog loop over the Jira project (AWL). Each iteration picks the
# next ready issue, hands it to a FRESH headless Claude Code session that
# follows .claude/skills/backlog-task, and gets back a typed result
# (scripts/agent/result-schema.json).
#
# Only this script talks to Jira, through the REST API with your API token. The
# agent has no Jira access at all (no MCP servers, no network route): it reads
# the issue from a task directory the script writes, and writes its report
# there. So the agent can't change task text, statuses or other issues.
#
# The agent's word isn't trusted: after every iteration this script checks the
# result against git, re-runs the gate itself, and (for DONE) has a second,
# read-only session review the diff. Only then does it post the report to the
# issue and move it. Any mismatch stops the loop and leaves the issue In Progress.
#
# Every Gradle run the script makes itself (the gate) runs under Anthropic's
# sandbox runtime, srt, with the same limits as the agent: it executes build
# scripts the agent may have written. Install it once, pinned:
#   npm install -g @anthropic-ai/sandbox-runtime@0.0.83
#
# Usage:  scripts/agent-loop.sh [max_iterations]   (default 5)
#         scripts/agent-loop.sh next               (print the next ready issue; checks Jira access)
#         scripts/agent-loop.sh settings           (print the generated agent and gate settings)
# Graceful stop: touch .agent-stop   (checked between iterations)
#
# Jira credentials: ~/.config/awl-agent/jira.env (mode 600), lines KEY=value:
#   JIRA_EMAIL=<your Atlassian account email>
#   JIRA_API_TOKEN=<token from id.atlassian.com/manage-profile/security/api-tokens>
#   JIRA_SITE=pvtitov.atlassian.net   (optional, this is the default)
#   JIRA_PROJECT=AWL                  (optional, this is the default)
# The file is read, never sourced, and the sandbox denies the agent reads of it.
#
# Issue conventions (see CLAUDE.md, "Autonomous backlog loop"):
#   label agent | human     who works the issue; the loop only takes `agent`
#   label proposed          waits for human approval (remove the label to approve)
#   label blocked           the agent stopped with questions (answer in a comment, remove the label)
#   "is blocked by" links   dependencies; every blocker must be in a Done status
#   board rank              order; the loop takes the highest-ranked ready issue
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
#   AGENT_JIRA_CONFIG       credentials file (default ~/.config/awl-agent/jira.env)
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"

MAX_TURNS="${AGENT_MAX_TURNS:-150}"
TASK_TIMEOUT="${AGENT_TASK_TIMEOUT:-60m}"
BUDGET="${AGENT_BUDGET_USD:-15}"
REVIEW_BUDGET="${AGENT_REVIEW_BUDGET_USD:-3}"
JIRA_CONFIG="${AGENT_JIRA_CONFIG:-$HOME/.config/awl-agent/jira.env}"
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

for tool in claude jq git curl; do command -v "$tool" >/dev/null || die "$tool not found"; done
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

# The sandbox allows reads everywhere unless denied. Credentials (the Jira token
# included), your own Gradle home, and the secrets of the other checkouts of
# this repo (a release keystore in ../wishlist/private, say) have no business in
# an agent build. This checkout's local.properties stays readable: the build reads it.
secret_paths() {
  printf '%s\n' "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.aws" "$HOME/.config/gcloud" "$HOME/.config/gh" \
    "$HOME/.netrc" "$HOME/.git-credentials" "$HOME/.gradle" "$HOME/.claude" "$HOME/.claude.json" \
    "$HOME/Library/Keychains" "$KOTLIN_DAEMON_DIR" "$ROOT/private" "$(dirname "$JIRA_CONFIG")"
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
        "WebSearch", "mcp__atlassian"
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

# ---------------------------------------------------------------- Jira access

[[ -f "$JIRA_CONFIG" ]] || die "Jira credentials not found: $JIRA_CONFIG (see the header of this script)"
# Read, not sourced, and kept in unexported variables, so the token never
# reaches the environment of the agent or the gate.
conf() { sed -n "s/^$1=//p" "$JIRA_CONFIG" | tail -n 1; }
J_EMAIL="$(conf JIRA_EMAIL)"
J_TOKEN="$(conf JIRA_API_TOKEN)"
J_SITE="$(conf JIRA_SITE)"; J_SITE="${J_SITE:-pvtitov.atlassian.net}"
J_PROJECT="$(conf JIRA_PROJECT)"; J_PROJECT="${J_PROJECT:-AWL}"
[[ -n "$J_EMAIL" && -n "$J_TOKEN" ]] || die "JIRA_EMAIL and JIRA_API_TOKEN must be set in $JIRA_CONFIG"

# The credentials go to curl through a config file descriptor, not argv, so
# they don't show up in `ps`.
jira() {  # jira METHOD PATH [extra curl args...]
  local method="$1" path="$2"; shift 2
  curl -sS --fail-with-body --max-time 120 -X "$method" \
    -K <(printf 'user = "%s:%s"\n' "$J_EMAIL" "$J_TOKEN") \
    -H 'Accept: application/json' "$@" "https://$J_SITE$path"
}
jira_json() { jira "$1" "$2" -H 'Content-Type: application/json' --data-binary @-; }

# Status categories (new / indeterminate / done) are used instead of status
# names, which are localized and editable per board.
READY_JQL="project = $J_PROJECT AND labels = agent AND labels not in (proposed, blocked, human) AND statusCategory = 2 ORDER BY Rank ASC"

next_task() {  # prints the key of the first ready issue whose "is blocked by" issues are all done
  local q
  q="$(jq -rn --arg s "$READY_JQL" '$s | @uri')"
  jira GET "/rest/api/2/search/jql?jql=$q&fields=summary,issuelinks&maxResults=100" | jq -r '
    [.issues[] | select([.fields.issuelinks[]? | select(.type.name == "Blocks" and .inwardIssue != null)
                         | .inwardIssue.fields.status.statusCategory.key != "done"] | any | not)]
    | first | if . then "\(.key)\t\(.fields.summary)" else empty end'
}

transition_to() {  # transition_to KEY new|indeterminate|done
  local id
  id="$(jira GET "/rest/api/2/issue/$1/transitions" \
        | jq -r --arg c "$2" '[.transitions[] | select(.to.statusCategory.key == $c)] | first | .id // empty')" \
    || die "can't read the transitions of $1"
  [[ -n "$id" ]] || die "$1 has no transition to a status in category '$2'"
  jq -n --arg id "$id" '{transition: {id: $id}}' | jira_json POST "/rest/api/2/issue/$1/transitions" >/dev/null \
    || die "can't move $1 to '$2'"
}

add_label() { jq -n --arg l "$2" '{update: {labels: [{add: $l}]}}' | jira_json PUT "/rest/api/2/issue/$1" >/dev/null || die "can't label $1 '$2'"; }

# Writes the issue (wiki markup, as Jira stores it) and its comments, oldest
# first, to $TASK_DIR/task.md, and downloads attached patches from earlier
# attempts to $TASK_DIR/previous/.
fetch_task() {
  local json name url
  json="$(jira GET "/rest/api/2/issue/$1?fields=summary,description,comment,labels,attachment,issuetype")" \
    || die "can't read $1"
  ISSUE_TYPE="$(jq -r '.fields.issuetype.id' <<<"$json")"
  TASK_SUMMARY="$(jq -r '.fields.summary' <<<"$json")"
  jq -r '"# \(.key): \(.fields.summary)\n\nLabels: \(.fields.labels | join(", "))\n\n## Description\n\n\(.fields.description // "")\n\n## Comments (oldest first)\n"
         + ([.fields.comment.comments[]? | "\n### \(.author.displayName), \(.created)\n\n\(.body)\n"] | join(""))' \
    <<<"$json" > "$TASK_DIR/task.md"
  mkdir -p "$TASK_DIR/previous"
  jq -r '.fields.attachment[]? | select(.filename | test("^[A-Za-z0-9._-]+\\.patch$")) | "\(.filename)\t\(.content)"' <<<"$json" \
    | while IFS=$'\t' read -r name url; do
        [[ "$url" == "https://$J_SITE/"* ]] || die "unexpected attachment URL for $name: $url"
        jira GET "${url#https://$J_SITE}" -L -o "$TASK_DIR/previous/$name" || die "can't download $name from $1"
      done
}

attach_files() {  # attach_files KEY: everything the agent left in $TASK_DIR/attach/
  local f n=0
  for f in "$TASK_DIR"/attach/*; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    [[ "$(basename "$f")" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "agent-loop: not attaching $f (unsafe name)"; continue; }
    (( $(wc -c <"$f") <= 10485760 )) || { echo "agent-loop: not attaching $f (over 10 MB)"; continue; }
    (( ++n <= 20 )) || { echo "agent-loop: attached 20 files, skipping the rest"; break; }
    jira POST "/rest/api/2/issue/$1/attachments" -H 'X-Atlassian-Token: no-check' -F "file=@$f" >/dev/null \
      || die "can't attach $f to $1"
  done
}

publish_report() {  # publish_report KEY HEADER: the agent's report as a comment, plus its attachments
  local body report="$TASK_DIR/report.md"
  mkdir -p "$TASK_DIR/attach"
  if (( $(wc -c <"$report") > 30000 )); then  # Jira's comment limit is 32767 characters
    cp "$report" "$TASK_DIR/attach/report-$stamp.md"
    body="$2"$'\n\n'"The report is too long for a comment; it is attached as report-$stamp.md."
  else
    body="$2"$'\n\n'"$(cat "$report")"
  fi
  attach_files "$1"
  jq -n --arg b "$body" '{body: $b}' | jira_json POST "/rest/api/2/issue/$1/comment" >/dev/null \
    || die "can't comment on $1"
}

create_proposed() {  # create_proposed KEY: the agent's proposed follow-ups, as `proposed` issues
  local i n new
  n="$(jq -r '.structured_output.proposed_tasks // [] | length' <<<"$res")"
  for ((i = 0; i < n && i < 5; i++)); do
    new="$(jq -n --argjson t "$(jq -c ".structured_output.proposed_tasks[$i]" <<<"$res")" \
             --arg p "$J_PROJECT" --arg type "$ISSUE_TYPE" --arg from "$1" \
             '{fields: {project: {key: $p}, issuetype: {id: $type}, summary: ($t.summary | .[0:250]),
                        description: "Proposed by the agent while working on \($from).\n\n\($t.description)",
                        labels: ["agent", "proposed"]}}' \
           | jira_json POST /rest/api/2/issue | jq -r .key)" || die "can't create proposed task $((i + 1)) from $1"
    jq -n --arg a "$new" --arg b "$1" '{type: {name: "Relates"}, inwardIssue: {key: $a}, outwardIssue: {key: $b}}' \
      | jira_json POST /rest/api/2/issueLink >/dev/null || die "can't link $new to $1"
    echo "agent-loop: proposed $new: $(jq -r ".structured_output.proposed_tasks[$i].summary" <<<"$res")"
  done
}

if [[ "${1:-}" == next ]]; then
  next="$(next_task)" || die "Jira search failed (check $JIRA_CONFIG)"
  echo "${next:-no ready issue in $J_PROJECT}"
  exit 0
fi

# ------------------------------------------------------------------ the loop

MAX_ITER="${1:-5}"
[[ "$MAX_ITER" =~ ^[0-9]+$ ]] || die "usage: scripts/agent-loop.sh [max_iterations] | next | settings"

branch="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$branch" =~ ^(main|master|HEAD)$ && "${AGENT_ALLOW_MAIN:-0}" != 1 ]]; then
  die "refusing to run on '$branch'. Create a work branch first (git checkout -b agent/backlog), or set AGENT_ALLOW_MAIN=1"
fi
mkdir -p "$LOG_DIR"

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

  next="$(next_task)" || die "Jira search failed"
  [[ -n "$next" ]] || { echo "agent-loop: no ready issue in $J_PROJECT"; exit 0; }
  key="${next%%$'\t'*}"
  [[ "$key" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || die "unexpected issue key '$key'"

  base="$(git rev-parse HEAD)"
  refs_before="$(other_refs)"
  stamp="$(date +%Y%m%d-%H%M%S)"
  log="$LOG_DIR/$stamp-iter$i-$key.jsonl"
  # Inside the agent's writable temp dir; emptied for every task.
  TASK_DIR="$AGENT_TMP/task"
  rm -rf "$TASK_DIR"; mkdir -p "$TASK_DIR/attach"
  fetch_task "$key"
  cp "$TASK_DIR/task.md" "$LOG_DIR/$stamp-iter$i-$key-task.md"
  transition_to "$key" indeterminate
  echo "agent-loop: iteration $i/$MAX_ITER on '$branch': $key $TASK_SUMMARY (follow: tail -f $log | jq -c 'select(.type==\"assistant\") | .message.content[]? | {type, name, text}')"

  kill_agent_daemons
  set +e
  # --strict-mcp-config without --mcp-config: no MCP servers at all, so none of
  # your connectors (Jira included) is reachable from the agent session.
  env -u JIRA_API_TOKEN -u JIRA_EMAIL \
    "${TIMEOUT_CMD[@]}" claude -p "/backlog-task $TASK_DIR" \
      --settings "$SETTINGS" \
      --strict-mcp-config \
      --add-dir "$TASK_DIR" \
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
  # Kept with the logs: $AGENT_TMP is deleted on exit, and a stopped loop
  # leaves the report unpublished.
  [[ -f "$TASK_DIR/report.md" ]] && cp "$TASK_DIR/report.md" "$LOG_DIR/$stamp-iter$i-$key-report.md"

  res="$(result_of "$log")"
  echo "agent-loop: exit=$rc subtype=$(jq -r '.subtype // "none"' <<<"$res") cost=\$$(jq -r '.total_cost_usd // 0' <<<"$res") turns=$(jq -r '.num_turns // 0' <<<"$res") session=$(jq -r '.session_id // "?"' <<<"$res")"
  [[ $rc -eq 124 ]] && die "task timed out after $TASK_TIMEOUT. Inspect $log and git status; $key stays In Progress"
  # Not `.is_error // true`: jq's `//` also replaces an explicit false.
  [[ "$(jq -r '.is_error == false' <<<"$res")" == true ]] || die "session ended with an error (exit $rc). Inspect $log, $log.stderr and git status; $key stays In Progress"

  status="$(jq -r '.structured_output.status // empty' <<<"$res")"
  id="$(jq -r '.structured_output.task_id // empty' <<<"$res")"
  echo "agent-loop: result: ${status:-<none>} ${id} - $(jq -r '.structured_output.summary // ""' <<<"$res")"

  [[ "$(other_refs)" == "$refs_before" ]] || die "refs other than '$branch' changed during the session; inspect 'git for-each-ref'"
  case "$status" in
    DONE | BLOCKED) ;;
    *) die "iteration ended without a valid result (${status:-none}). Inspect $log and git status; $key stays In Progress" ;;
  esac
  [[ "$id" == "$key" ]] || die "agent reported '$id', but the task was $key"
  [[ -s "$TASK_DIR/report.md" ]] || die "agent reported $status $key but wrote no report.md"
  [[ -z "$(git status --porcelain)" ]] || die "agent reported $status $key but left uncommitted changes"
  header="*Agent loop:* $status ($stamp, session $(jq -r '.session_id // "?"' <<<"$res"))"

  if [[ "$status" == BLOCKED ]]; then
    # Work in progress goes to the issue as an attached patch, never into git.
    [[ "$(git rev-parse HEAD)" == "$base" ]] || die "agent reported BLOCKED but committed; inspect git log $base..HEAD"
    publish_report "$key" "$header"
    create_proposed "$key"
    add_label "$key" blocked
    transition_to "$key" new
    echo "agent-loop: $key blocked; its questions are in the last comment on the issue"
    continue
  fi

  [[ "$(git rev-parse HEAD)" != "$base" ]] || die "agent reported DONE $key but made no commit"
  bad_subjects="$(git log --format=%s "$base"..HEAD | grep -v "^$key: " || true)"
  [[ -z "$bad_subjects" ]] || die "commit subjects must start with '$key: ':"$'\n'"$bad_subjects"
  deleted_tests="$(git diff --diff-filter=D --name-only "$base"..HEAD -- app/src/test app/src/androidTest)"
  [[ -z "$deleted_tests" ]] || die "agent deleted test files:"$'\n'"$deleted_tests"
  ignored="$(git diff "$base"..HEAD -- app/src/test app/src/androidTest | grep -E '^\+.*@(Ignore|Disabled)\b' || true)"
  [[ -z "$ignored" ]] || die "agent added @Ignore/@Disabled to tests:"$'\n'"$ignored"

  run_gate "$LOG_DIR/$stamp-iter$i-gate.log"

  if [[ "${AGENT_REVIEW:-1}" != 0 ]]; then
    review_log="$LOG_DIR/$stamp-iter$i-review.json"
    echo "agent-loop: reviewing $key ($base..HEAD)"
    {
      sed -e "s/{{TASK_ID}}/$key/g" -e "s/{{BASE}}/$base/g" "$AGENT_DIR/review-prompt.md"
      printf '\n\n## The task, from Jira\n\n'; cat "$LOG_DIR/$stamp-iter$i-$key-task.md"
      printf '\n\n## The agent'"'"'s report\n\n'; cat "$LOG_DIR/$stamp-iter$i-$key-report.md"
      printf '\n\n## git log %s..HEAD\n\n' "$base"; git log --stat "$base"..HEAD
      printf '\n\n## git diff %s..HEAD\n\n```diff\n' "$base"; git diff "$base"..HEAD; printf '```\n'
    } | env -u JIRA_API_TOKEN -u JIRA_EMAIL "${TIMEOUT_CMD[@]}" claude -p \
          --tools "Read,Grep,Glob" \
          --strict-mcp-config \
          --max-budget-usd "$REVIEW_BUDGET" \
          --output-format json \
          --json-schema "$(cat "$AGENT_DIR/review-schema.json")" \
          --no-session-persistence \
          >"$review_log" 2>"$review_log.stderr" || die "review session failed, see $review_log.stderr"
    verdict="$(jq -r '.structured_output.verdict // empty' "$review_log")"
    echo "agent-loop: review verdict: ${verdict:-<none>}"
    [[ "$verdict" == APPROVE ]] || die "reviewer did not approve $key (commit kept, issue stays In Progress). Findings:"$'\n'"$(jq -r '.structured_output.findings[]? | "- \(.file):\(.line // "?") \(.problem)"' "$review_log")"
  fi

  publish_report "$key" "$header, commits $(git rev-parse --short "$base")..$(git rev-parse --short HEAD) on $branch"
  create_proposed "$key"
  transition_to "$key" done
  echo "agent-loop: $key done and verified"
done

echo "agent-loop: reached max iterations ($MAX_ITER)"
