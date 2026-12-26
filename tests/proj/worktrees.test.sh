#!/bin/bash
# lib/worktrees.sh. Alone: bash tests/proj.test.sh worktrees
. "$(dirname "$0")/setup.sh"

# One finished task on its own branch in a checkout.
r="$(mktemp -d)"; g() { git -C "$r" -c user.name=t -c user.email=t@t "$@"; }
git -C "$r" init -q -b main; g commit -q --allow-empty -m init
task_workdir "$r" c1 0; td="$HUB/tasks/demo/c1"; mkdir -p "$td"

# diff shows the task branch even after the checkout moved on; close only switches back when clean.
printf 'PROJECT=demo\nWORKDIR=%s\nBRANCH=agent/c1\nBASE=main\n' "$r" > "$td/meta"; echo 0 > "$td/exit"
g commit -q --allow-empty -m "task work"
check "diff lists the task branch commits" 1 "$(cmd_diff c1 | grep -c 'task work')"
echo x > "$r/f.txt"
check "close keeps a dirty checkout on the branch" "agent/c1" "$(cmd_close c1 >/dev/null; git -C "$r" rev-parse --abbrev-ref HEAD)"
rm "$r/f.txt"; cmd_close c1 >/dev/null
check "close switches a clean checkout back to main" "main" "$(git -C "$r" rev-parse --abbrev-ref HEAD)"
check "close keeps the task branch" yes "$(git -C "$r" rev-parse -q --verify agent/c1 >/dev/null && echo yes || echo no)"
check "diff still shows the branch after close" 1 "$(cmd_diff c1 | grep -c 'task work')"

rm -rf "$r" "$td"

# proj clean: worktrees of merged work go, everything else stays.
c="$(cd "$(mktemp -d)" && pwd -P)"; git init -q --bare -b main "$c/o.git"; git clone -q "$c/o.git" "$c/r" 2>/dev/null; r="$c/r"
g() { git -c user.name=t -c user.email=t@t "$@"; }
git -C "$r" switch -q -c main 2>/dev/null || true; g -C "$r" commit -q --allow-empty -m a; git -C "$r" push -q origin main 2>/dev/null; git -C "$r" remote set-head origin main
echo /.worktrees/ >> "$r/.git/info/exclude"; echo /.claude/worktrees/ >> "$r/.git/info/exclude"
printf 'PROJECT_DIR=%s\n' "$r" > "$(env_file cl)"
wt() { git -C "$r" worktree add -q -b "$2" "$r/$1/$3"; }   # wt <folder> <branch> <name>
for n in merged squash open dirty busy; do wt .worktrees "agent/$n" "$n"; mkdir -p "$HUB/tasks/cl/$n"; printf 'BRANCH=agent/%s\nWORKDIR=%s\n' "$n" "$r/.worktrees/$n" > "$HUB/tasks/cl/$n/meta"; done
for n in merged squash open dirty busy; do g -C "$r/.worktrees/$n" commit -q --allow-empty -m "$n"; done
for n in merged dirty busy; do g -C "$r" merge -q -m m "agent/$n"; done; git -C "$r" push -q origin main 2>/dev/null
echo x > "$r/.worktrees/dirty/x"; git -C "$r/.worktrees/merged" branch -m feat/merged
wt .claude/worktrees sub sub; wt .claude/worktrees lock lock; git -C "$r" worktree lock "$r/.claude/worktrees/lock"
wt .worktrees outer outer; git -C "$r" worktree add -q -b inner "$r/.worktrees/outer/.claude/worktrees/inner"; echo x > "$r/.worktrees/outer/.claude/worktrees/inner/x"
( set +e; gh() { git -C "$c/r" rev-parse agent/squash; }; running_tasks() { echo "$HUB/tasks/cl/busy"; }
  o="$(cmd_clean cl --dry-run)"; echo "$o" | grep -c '^would remove' > "$c/dry"; ls "$r/.worktrees" | wc -l | tr -d ' ' >> "$c/dry"
  CLEAN_HOURS=24 clean_auto > "$c/auto"; cmd_clean cl > "$c/out" )
check "clean: dry run removes nothing" "4 6" "$(tr '\n' ' ' < "$c/dry" | sed 's/ $//')"
check "clean: automatic run leaves fresh ones" "" "$(cat "$c/auto")"
check "clean: merged, squash-merged and subagent worktrees go" "merged squash sub" "$(sed -n 's/^removed  .*worktrees\/\([a-z]*\) .*/\1/p' "$c/out" | sort | tr '\n' ' ' | sed 's/ $//')"
check "clean: the rest stays, with the reason" "busy:a task is running dirty:uncommitted changes inner:uncommitted changes lock:locked open:not merged outer:holds another worktree" \
  "$(sed -n 's/^kept .*worktrees\/\([a-z]*\): /\1:/p' "$c/out" | sort | tr '\n' ' ' | sed 's/ $//')"
check "clean: branches stay" 2 "$(git -C "$r" branch --list feat/merged agent/squash | wc -l | tr -d ' ')"
check "clean: a renamed branch is remembered" feat/merged "$(meta "$HUB/tasks/cl/merged" BRANCH)"
check "close refuses a folder holding another worktree" yes "$(d="$HUB/tasks/cl/outer"; mkdir -p "$d"; printf 'PROJECT=cl\nBRANCH=outer\nWORKDIR=%s\n' "$r/.worktrees/outer" > "$d/meta"; echo 0 > "$d/exit"; o="$( (cmd_close outer) 2>&1 || true)"; case "$o" in (*"another worktree is inside"*) echo yes ;; (*) echo no ;; esac)"
d="$HUB/tasks/cl/merged"; echo PROJECT=cl >> "$d/meta"; echo 0 > "$d/exit"; echo '{"type":"system","subtype":"init","session_id":"s-9"}' > "$d/log.jsonl"; mkdir -p "$HUB/sessions/cl"; : > "$HUB/sessions/cl/s-9.jsonl"
( launch() { :; }; cmd_reply merged more )
check "reply brings a removed worktree back" feat/merged "$(git -C "$r/.worktrees/merged" rev-parse --abbrev-ref HEAD)"
rm -rf "$c" "$(env_file cl)" "$HUB/tasks/cl" "$HUB/sessions/cl"

finish
