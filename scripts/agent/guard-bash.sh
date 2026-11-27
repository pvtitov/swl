#!/usr/bin/env bash
# PreToolUse hook for Bash, loaded only by scripts/agent-loop.sh (via --settings).
# Permission prefix rules can't express "git add, but not -A", and they're easy
# to sidestep with chained commands, so this checks the whole command string.
# Exit 2 = block; stderr goes back to the agent as the reason.
set -euo pipefail

cmd="$(jq -r '.tool_input.command // empty')"
[[ -z "$cmd" ]] && exit 0

block() { echo "agent-loop guard: blocked: $1. See .claude/skills/backlog-task/SKILL.md (Hard rules)." >&2; exit 2; }

# Word boundary that works in BSD and GNU grep -E.
b='(^|[^[:alnum:]_-])'

git_add_bulk="${b}git[[:space:]]+add([[:space:]]+[^;&|]*)?[[:space:]](-A|--all|-u|--update|\.|:/|\*)([[:space:];&|]|$)"
echo "$cmd" | grep -Eq "$git_add_bulk" && block "bulk 'git add'; stage the files you changed by path"
echo "$cmd" | grep -Eq "${b}git[[:space:]]+add[^;&|]*(private/|\.properties)" && block "staging private/ or *.properties"
echo "$cmd" | grep -Eq -- "--no-verify" && block "--no-verify"
echo "$cmd" | grep -Eq "${b}git[[:space:]]+commit[^;&|]*--amend" && block "amending commits"
echo "$cmd" | grep -Eq "${b}git[[:space:]]+(push|reset|rebase|checkout|switch|clean|stash|merge|cherry-pick|revert|tag|update-ref|filter-branch|replace|config|worktree|gc|reflog|remote)([[:space:]]|$)" \
  && block "this git subcommand changes history, branches or repo config"
echo "$cmd" | grep -Eq "${b}git[[:space:]]+branch[[:space:]]+([^;&|]*[[:space:]])?(-[a-zA-Z]*[dDmMfcC][a-zA-Z]*|--delete|--move|--copy|--force)([[:space:]]|$)" && block "deleting/moving branches"
echo "$cmd" | grep -Eq "${b}find[[:space:]][^;&|]*(-delete|-exec|-execdir|-ok)" && block "find with -delete/-exec"
echo "$cmd" | grep -Eq "${b}rm[[:space:]]+-[a-zA-Z]*[rR]" && block "recursive rm"
exit 0
