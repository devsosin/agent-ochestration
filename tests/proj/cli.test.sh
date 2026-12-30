#!/bin/bash
# bin/proj itself: dispatch, help, and that no command is left out of help or docs. Alone: bash tests/proj.test.sh cli
. "$(dirname "$0")/setup.sh"

# Help: one command's entries only, --help never runs the command.
check "help <command> shows only that command" "proj reply" "$(usage reply | awk '{print $1, $2}')"
check "help <command> includes its options" 1 "$(usage task | grep -c -- '--worktree')"
check "help stops at the next command" 0 "$(usage task | grep -c 'proj reply' || true)"
check "help finds commands listed together" 1 "$(usage shell | wc -l | tr -d ' ')"
check "help for an unknown command" "no such command: nope" "$( (usage nope) 2>&1 | grep -o 'no such command: nope' || true)"
check "<command> --help prints help and runs nothing" "proj build" "$( (docker() { echo ran; }; main build --help) | awk '{print $1, $2}')"
check "an unknown command shows the help and fails" "1 1" "$(o="$( (main nope) 2>&1)" && rc=0 || rc=$?; echo "$rc $(printf '%s\n' "$o" | grep -c '^Tasks$')")"
check "no locale set by bash itself (crashes in Homebrew's bash on macOS): env LC_ALL=C" "" "$(cd "$(dirname "$0")/../.." && grep -nE '(^|[|;({&]|then|do|else)[[:space:]]*(LC_[A-Z]+|LANG)=' bin/proj lib/*.sh)"

# Nothing is forgotten when a command is added: a "#?" line in its own file and docs/proj.md.
for c in $(declare -F | sed -n 's/^declare -f cmd_//p'); do
  file="$(grep -l "^cmd_$c()" "$REPO_DIR"/lib/*.sh)"
  check "$c: help sits in its file" yes "$(sed -n 's/^#?   proj \([^ ]*\) .*/|\1|/p' "$file" | grep -cF "|$c|" | sed 's/^[1-9].*/yes/')"
  check "$c: in docs/proj.md" yes "$(grep -qE "proj ([a-z]+\|)*$c([^a-z-]|\$)" "$REPO_DIR/docs/proj.md" && echo yes || echo no)"
done
for f in "$REPO_DIR"/lib/*.sh; do
  check "$(basename "$f"): its help is printed" "" "$(sed -n 's/^#? \(  .*\)/\1/p' "$f" | while IFS= read -r l; do usage_text | grep -cxF -- "$l" >/dev/null || echo "$l"; done)"
done

finish
