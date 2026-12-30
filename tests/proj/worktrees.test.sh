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
echo x > "$r/f.txt"; git -C "$r" add f.txt
check "close keeps a dirty checkout on the branch" "agent/c1" "$(cmd_close c1 >/dev/null; git -C "$r" rev-parse --abbrev-ref HEAD)"
git -C "$r" rm -q --cached f.txt; cmd_close c1 >/dev/null
check "close switches a checkout with only untracked files back to main" "main x" "$(git -C "$r" rev-parse --abbrev-ref HEAD) $(cat "$r/f.txt")"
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
check "clean: the rest stays, with the reason" "busy:a task is running dirty:merged, but with uncommitted changes inner:merged, but with uncommitted changes lock:locked open:not merged outer:holds another worktree" \
  "$(sed -n 's/^kept .*worktrees\/\([a-z]*\): /\1:/p' "$c/out" | sort | tr '\n' ' ' | sed 's/ $//')"
check "clean: merged ones with changes are listed with them, and stay" "?? x x" "$(sed -n '/dirty: merged/{n;s/^ *//p;}' "$c/out") $(cat "$r/.worktrees/dirty/x")"
check "clean: branches stay" 2 "$(git -C "$r" branch --list feat/merged agent/squash | wc -l | tr -d ' ')"
check "clean: a renamed branch is remembered" feat/merged "$(meta "$HUB/tasks/cl/merged" BRANCH)"
check "close refuses a folder holding another worktree" yes "$(d="$HUB/tasks/cl/outer"; mkdir -p "$d"; printf 'PROJECT=cl\nBRANCH=outer\nWORKDIR=%s\n' "$r/.worktrees/outer" > "$d/meta"; echo 0 > "$d/exit"; o="$( (cmd_close outer) 2>&1 || true)"; case "$o" in (*"another worktree is inside"*) echo yes ;; (*) echo no ;; esac)"
d="$HUB/tasks/cl/merged"; echo PROJECT=cl >> "$d/meta"; echo 0 > "$d/exit"; echo '{"type":"system","subtype":"init","session_id":"s-9"}' > "$d/log.jsonl"; mkdir -p "$HUB/sessions/cl"; : > "$HUB/sessions/cl/s-9.jsonl"
( launch() { :; }; can_launch() { :; }; cmd_reply merged more )
check "reply brings a removed worktree back" feat/merged "$(git -C "$r/.worktrees/merged" rev-parse --abbrev-ref HEAD)"
rm -rf "$c" "$(env_file cl)" "$HUB/tasks/cl" "$HUB/sessions/cl"

# --from <task> --worktree goes on in that task's worktree, with its build output, when nobody uses it.
r="$(cd "$(mktemp -d)" && pwd -P)"; git -C "$r" init -q -b main; echo a > "$r/a"; git -C "$r" add a; g -C "$r" commit -q -m a
printf 'PROJECT_DIR=%s\n' "$r" > "$(env_file fr)"
go() { ( launch() { :; }; can_launch() { PLACE_ACCOUNT=x; }; new_task_id() { mkdir -p "$HUB/tasks/fr/$NEW"; echo "$NEW"; }; running_tasks() { [ -z "${RUN:-}" ] || echo "$HUB/tasks/fr/$RUN"; }; "$@" ) 2>&1; }
at() { echo "$(basename "$(meta "$HUB/tasks/fr/$1" WORKDIR)") $(meta "$HUB/tasks/fr/$1" BRANCH)"; }
NEW=t1 go cmd_task fr --worktree one; echo 0 > "$HUB/tasks/fr/t1/exit"; mkdir "$r/.worktrees/t1/target"
g -C "$r/.worktrees/t1" commit -q --allow-empty -m one; one="$(git -C "$r/.worktrees/t1" rev-parse HEAD)"
NEW=t2 go cmd_task fr --from t1 --worktree two
check "--from --worktree: same folder and branch" "t1 agent/t1 $one yes" "$(at t2) $(meta "$HUB/tasks/fr/t2" SHA) $([ -d "$r/.worktrees/t1/target" ] && echo yes)"
check "--from --worktree: the agent is told what the branch holds" yes "$(case "$(earlier_note "$HUB/tasks/fr/t2")" in (*"This branch holds earlier work"*) echo yes ;; esac)"
o="$(NEW=t3 go cmd_task fr --from t1 --worktree x)"
check "--from --worktree: not while another task was just started there" "t3 agent/t3 1" "$(at t3) $(printf '%s' "$o" | grep -c 'not reused: task t2 works in it')"
check "reply and close wait for the other task in the folder" "75 1" "$(echo '{"type":"system","subtype":"init","session_id":"s-f"}' > "$HUB/tasks/fr/t1/log.jsonl"; mkdir -p "$HUB/sessions/fr/-a"; : > "$HUB/sessions/fr/-a/s-f.jsonl"
  RUN=t2 go cmd_reply t1 more >/dev/null && echo 0 || echo $?) $(RUN=t2 go cmd_close t1 | grep -c 'task t2 works in')"
echo 0 > "$HUB/tasks/fr/t2/exit"; echo b > "$r/.worktrees/t1/a"
NEW=t4 go cmd_task fr --from t2 --worktree x >/dev/null
check "--from --worktree: uncommitted changes stay alone, in a folder nobody else gets" "t4 agent/t4 b" "$(at t4) $(cat "$r/.worktrees/t1/a")"
git -C "$r/.worktrees/t1" checkout -q a; touch -t 202001010000 "$HUB/tasks/fr/t1/exit"
check "clean: the last task in a shared folder counts" yes "$([ $(( $(date +%s) - $(worktree_used "$r/.worktrees/t1" fr) )) -lt 600 ] && [ "$(worktree_tasks fr "$r/.worktrees/t1" | wc -l | tr -d ' ')" = 2 ] && echo yes)"
NEW=t5 go cmd_task fr --from t1 five
check "--from without --worktree: a new branch in the checkout, as before" "$(basename "$r") agent/t5" "$(at t5)"
rm -rf "$r" "$(env_file fr)" "$HUB/tasks/fr" "$HUB/sessions/fr"

# Logs: LOG_DAYS after the end compressed, session files gone; status, logs and transcript still work.
mk() { # mk <task> <session> <days since the end, "" = not ended> <last log line>
  local d="$HUB/tasks/demo/$1" s="$HUB/sessions/demo/-repo"; mkdir -p "$d" "$s/$2/subagents"
  printf 'PROJECT=demo\nWORKDIR=/nonexistent\nBRANCH=\nACCOUNT=a\n' > "$d/meta"; echo "prompt $1" | tee "$d/prompt.txt" > "$d/prompts.log"
  printf '%s\n' "{\"type\":\"system\",\"subtype\":\"init\",\"session_id\":\"$2\",\"model\":\"m-1\"}" \
    '{"type":"assistant","parent_tool_use_id":null,"message":{"id":"m","content":[{"type":"text","text":"step one"}],"usage":{"input_tokens":42000}}}' "$4" > "$d/log.jsonl"
  : > "$s/$2.jsonl"; : > "$s/$2/subagents/a.jsonl"
  [ -z "$3" ] || { echo 0 > "$d/exit"; touch -t "$(perl -MPOSIX -e 'print strftime("%Y%m%d%H%M", localtime(time - 86400 * $ARGV[0]))' "$3")" "$d/exit"; }
}
ok='{"type":"result","is_error":false,"result":"all good"}'
mk old1 s-old1 31 "$ok"; mk old2 s-old2 40 '{"type":"result","is_error":true,"result":"boom"}'; mk new1 s-new1 29 "$ok"; mk lost1 s-lost1 "" "$ok"
mk evil '../../../keep' 40 "$ok"; mkdir -p "$HUB/keep"; mkdir "$HUB/sessions/demo/-repo/memory"
printf 'PROJECT_DIR=/nonexistent\nACCOUNT=a\n' > "$(env_file demo)"
sess() { ls "$HUB/sessions/demo/-repo" | tr '\n' ' '; }; before="$(sess)"; st="$(cmd_status old1)"; sl="$(cmd_logs old1)"
check "logs: dry run names the old ones and changes nothing" "evil old1 old2 $before" \
  "$(cmd_clean demo --dry-run | sed -n 's|^would archive demo/\([a-z0-9]*\) .*|\1|p' | sort | tr '\n' ' ')$(sess)"
check "logs: LOG_DAYS=0 keeps all" "" "$(LOG_DAYS=0; cmd_clean demo)"
cmd_clean demo > /dev/null
gz() { ( cd "$HUB/tasks/demo" && ls */"$1" | tr '\n' ' ' ); }
check "logs: old ones compressed, newer and unfinished ones not" "evil/log.jsonl.gz old1/log.jsonl.gz old2/log.jsonl.gz lost1/log.jsonl new1/log.jsonl" "$(echo $(gz log.jsonl.gz) $(gz log.jsonl))"
check "logs: only their session files are gone" "memory s-lost1 s-lost1.jsonl s-new1 s-new1.jsonl" "$(echo $(sess))"
check "logs: a session id with a path deletes nothing" yes "$([ -d "$HUB/keep" ] && echo yes || echo no)"
check "logs: status as before" "$st" "$(cmd_status old1)"
check "logs: proj logs as before" "$sl" "$(cmd_logs old1)"
check "logs: list keeps state and context" "done 42k failed 42k" "$(echo $(status_list demo | awk '$1 ~ /^old/ { print $3, $5 }'))"
check "logs: no new activity for proj idle" "" "$(find "$HUB/tasks/demo/old1" -newer "$HUB/tasks/demo/new1/exit" -name meta)"
check "logs: transcript from the archived log" "1 1" "$(cmd_transcript old1 >/dev/null; f="$HUB/tasks/demo/old1/transcript.md"; echo "$(grep -c '^prompt old1' "$f") $(grep -c '^step one' "$f")")"
echo "the full one" > "$HUB/tasks/demo/old2/transcript.md"; cmd_transcript old2 > /dev/null
check "logs: an earlier full transcript stays" "the full one" "$(cat "$HUB/tasks/demo/old2/transcript.md")"
check "logs: reply points to --from" "--from old1" "$( (cmd_reply old1 more) 2>&1 | grep -o -- '--from old1' || true)"
mk cx s-cx 40 "$ok"; printf 'AGENT=codex\nWORKDIR=%s\n' "$HUB" >> "$HUB/tasks/demo/cx/meta"; cmd_clean demo >/dev/null
( launch() { :; }; can_launch() { :; }; cmd_reply cx more )
check "logs: a Codex task's reply unpacks the log" "cx/log.jsonl" "$(cd "$HUB/tasks/demo" && ls cx/log.jsonl*)"
echo x > "$HUB/tasks/demo/heavy.log"; cmd_clean demo >/dev/null
check "heavy.log: a small one stays" x "$(cat "$HUB/tasks/demo/heavy.log")"
( HEAVY_LOG_MAX=1; cmd_clean demo --dry-run | grep -c 'would rotate' ; cmd_clean demo ) > "$HUB/rot"
check "heavy.log: a large one becomes heavy.log.1" "1 x no" "$(head -1 "$HUB/rot") $(cat "$HUB/tasks/demo/heavy.log.1") $([ -e "$HUB/tasks/demo/heavy.log" ] && echo yes || echo no)"
mk gone s-gone 40 "$ok"; rm "$(env_file demo)"; ( CLEAN_HOURS=0; rm -f "$HUB/clean.stamp"; clean_auto ) > "$HUB/auto"
check "logs: automatic run, also for a removed project and with CLEAN_HOURS=0" 1 "$(grep -c 'archived demo/gone$' "$HUB/auto")"

finish
