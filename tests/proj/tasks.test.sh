#!/bin/bash
# lib/tasks.sh. Alone: bash tests/proj.test.sh tasks
. "$(dirname "$0")/setup.sh"

rm -f "$(env_file demo)"   # registered further down

# Task state from files only (no container needed for finished tasks).
d="$AGENT_HUB_HOME/tasks/demo/t1"; mkdir -p "$d"
printf 'PROJECT=demo\nBRANCH=agent/t1\n' > "$d/meta"; echo "demo prompt" > "$d/prompt.txt"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"s-123"}' \
  '{"type":"result","is_error":false,"result":"all good","total_cost_usd":0.1}' > "$d/log.jsonl"
echo 0 > "$d/exit"
check "session id from init event" "s-123" "$(session_id "$d")"
check "result text"                "all good" "$(result_field "$d" result)"
check "finished task is done"      "done" "$(task_state "$d")"
cp "$d/log.jsonl" "$d/log.bak"
printf '%s\n' '{"type":"result","is_error":true,"result":"boom"}' '{"type":"user","text":"\"result\" is_error false"}' >> "$d/log.jsonl"
check "last result event decides: error is failed" "failed boom" "$(task_state "$d") $(result_field "$d" result)"
mv "$d/log.bak" "$d/log.jsonl"
echo 1 > "$d/exit"
check "non-zero exit is failed"    "failed" "$(task_state "$d")"
check "meta reads last value"      "agent/t1" "$(meta "$d" BRANCH)"
check "finished tasks are not running" "" "$(running_tasks)"
# Unfinished tasks: one docker exec per project; only live pids in running containers count (this shell's pid is a live one).
( mkdir -p "$AGENT_HUB_HOME/projects"; dlog="$AGENT_HUB_HOME/docker.log"
  for p in many off; do
    printf 'PROJECT_DIR=/nonexistent\nACCOUNT=a\n' > "$(env_file "$p")"
    for i in 1 2 3 4; do
      t="$AGENT_HUB_HOME/tasks/$p/$i"; mkdir -p "$t"; printf 'PROJECT=%s\nACCOUNT=a\n' "$p" > "$t/meta"
      [ "$i" != 2 ] || printf 'ACCOUNT=b\nSIZE=large\n' >> "$t/meta"
      case "$i" in 1|2) echo $$ ;; 3) echo 99999999 ;; 4) : ;; esac > "$t/pid"   # 3: lost, 4: no pid yet
    done
  done
  docker() { echo "$1" >> "$dlog"; case "$1" in
    ps) printf '%s\n' 'proj-many-agent-1 running' 'proj-off-agent-1 exited' ;;
    exec) [ "$2" = proj-many-agent-1 ] || return 1; shift 2; "$@" ;; esac; }
  running_tasks > "$AGENT_HUB_HOME/running.out"; : > "$dlog"
  printf 'first line\nsecond\n' > "$AGENT_HUB_HOME/tasks/many/1/prompt.txt"
  status_list many > "$AGENT_HUB_HOME/status.out"; cp "$dlog" "$AGENT_HUB_HOME/docker-status.log"; : > "$dlog"
  cmd_ls > "$AGENT_HUB_HOME/ls.out"
  docker() { return 1; }; cmd_ls > "$AGENT_HUB_HOME/ls-down.out" )
check "running tasks: live pids only" "many/1 many/2 " "$(sed "s|^$AGENT_HUB_HOME/tasks/||" "$AGENT_HUB_HOME/running.out" | tr '\n' ' ')"
check "status: state of every unfinished task" "running running lost lost " "$(awk '$2 == "many" {print $3}' "$AGENT_HUB_HOME/status.out" | tr '\n' ' ')"
check "status: count and prompt's first line" "tasks running 2/$MAX_TASKS (MAX_TASKS)|first line" "$(sed -n 1p "$AGENT_HUB_HOME/status.out")|$(sed -n 's/^1 .* running  *a  *-  *small  *-  *-  *//p' "$AGENT_HUB_HOME/status.out")"
check "status calls docker once per project with unfinished tasks" "exec exec " "$(tr '\n' ' ' < "$AGENT_HUB_HOME/docker-status.log")"
check "ls counts running tasks" "running 2" "$(awk '$1 == "many" {print $3, $4}' "$AGENT_HUB_HOME/ls.out")"
check "ls: each running task with its account and size" "  - 1 in progress a small|  - 2 in progress b large|" "$(sed -n '/^  - /{s/   */ /g;s/^ /  /;p;}' "$AGENT_HUB_HOME/ls.out" | tr '\n' '|')"
check "status: account of every task" "a b a a " "$(awk '$2 == "many" {print $4}' "$AGENT_HUB_HOME/status.out" | tr '\n' ' ')"
printf 'ACCOUNT=a\nHELPER=main\nAGENT=codex\n' > "$AGENT_HUB_HOME/tasks/many/4/meta"
check "a codex task shows its Codex account" codex:main "$(run_account "$AGENT_HUB_HOME/tasks/many/4")"
check "ls: a stopped container runs nothing" "exited 0" "$(awk '$1 == "off" {print $3, $4}' "$AGENT_HUB_HOME/ls.out")"
check "ls calls docker once, plus once per running project" "ps exec " "$(tr '\n' ' ' < "$AGENT_HUB_HOME/docker.log")"
check "ls without docker shows absent" "absent 0" "$(awk '$1 == "many" {print $3, $4}' "$AGENT_HUB_HOME/ls-down.out")"
rm -rf "$AGENT_HUB_HOME/tasks/many" "$AGENT_HUB_HOME/tasks/off" "$(env_file many)" "$(env_file off)"
# proj status: the last 10 that ended, by their end; several ids in one call. proj logs: the last 40.
printf 'PROJECT_NAME=li\n' > "$(env_file li)"
for i in 01 02 03 04 05 06 07 08 09 10 11 12; do
  t="$HUB/tasks/li/e$i"; mkdir -p "$t"; printf 'PROJECT=li\nACCOUNT=a\nSIZE=large\n' > "$t/meta"; echo 0 > "$t/exit"; touch -t "2601$i""0000" "$t/exit"; done
touch -t 202602010000 "$HUB/tasks/li/e01/exit"   # a reply made the oldest one end last
printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-9","usage":{"input_tokens":42000}}}' '{"type":"result","is_error":false,"total_cost_usd":1.234}' > "$HUB/tasks/li/e01/log.jsonl"
o="$(cmd_status li)"
check "status: the last 10 that ended, and how to see the rest" "e01 e12 e11 e10 e09 e08 e07 e06 e05 e04|(2 older: proj status li --all)" "$(printf '%s\n' "$o" | awk '$2 == "li" {print $1}' | paste -sd' ' -)|$(printf '%s\n' "$o" | tail -1)"
check "status --all: every task" "12 12 0" "$(cmd_status li --all | grep -c '^e') $(cmd_status --all li | grep -c '^e') $(cmd_status li --all | grep -c older || true)"
check "status: size, model, cost in the list" "42k large opus-9 \$1.23" "$(printf '%s\n' "$o" | awk '$1 == "e01" {print $5, $6, $7, $8}')"
check "status with several ids: one line each" "e02 done|e03 done|nope unknown" "$(cmd_status e02 e03 nope | awk 'NR > 1 {print $1, ($2 == "li" ? $3 : $2)}' | paste -sd'|' -)"
i=0; while [ $i -lt 45 ]; do i=$((i + 1)); printf '{"type":"assistant","message":{"content":[{"type":"text","text":"m%s\\nx"}]}}\n' $i; done > "$HUB/tasks/li/e02/log.jsonl"
check "logs: the last 40 messages, --all every one" "(5 earlier: proj logs e02 --all) m6 40 45" "$(echo $(cmd_logs e02 | sed -n 1,2p)) $(cmd_logs e02 | grep -c '^m') $(cmd_logs e02 --all | grep -c '^m')"
rm -rf "$HUB/tasks/li" "$(env_file li)"
check "wait returns at once for a finished task" 0 "$(wait_task "$d" 5 >/dev/null; echo $?)"

# Removed projects' tasks are hidden from the list.
mkdir -p "$AGENT_HUB_HOME/projects"
check "task of unregistered project hidden" 0 "$(status_list '*' | grep -c t1 || true)"
printf 'PROJECT_NAME=demo\n' > "$(env_file demo)"
check "task of registered project listed" 1 "$(status_list '*' | grep -c t1 || true)"
check "status shows running count and MAX_TASKS" "tasks running 0/$MAX_TASKS (MAX_TASKS)" "$(status_list '*' | sed -n 1p)"

# Task ids: yymmdd-HHMMSS-NNNN, reserved by their dir, unique even for many tasks in the same second.
i1="$(new_task_id demo)"
check "task id format" yes "$(echo "$i1" | grep -qE '^[0-9]{6}-[0-9]{6}-[0-9]{4}$' && echo yes || echo no)"
check "task id dir is reserved" yes "$([ -d "$AGENT_HUB_HOME/tasks/demo/$i1" ] && echo yes || echo no)"
ids="$(for _ in 1 2 3 4 5 6 7 8; do new_task_id demo & done; wait)"
check "parallel task ids are unique" 8 "$(echo "$ids" | sort -u | grep -c .)"
for i in $i1 $ids; do rmdir "$AGENT_HUB_HOME/tasks/demo/$i"; done

# Tasks run in the checkout on a new branch from the default branch; --worktree opts into .worktrees/<id>.
r="$(mktemp -d)"; g() { git -C "$r" -c user.name=t -c user.email=t@t "$@"; }
git -C "$r" init -q -b main; g commit -q --allow-empty -m init
g switch -q -c agent/old; g commit -q --allow-empty -m old   # an earlier task's branch is still checked out
task_workdir "$r" c1 0
check "checkout task: workdir is the checkout" "$r" "$WORKDIR"
check "checkout task: new branch checked out" "agent/c1" "$(git -C "$r" rev-parse --abbrev-ref HEAD)"
check "checkout task: branches from the default branch" "main" "$BASE"
check "checkout task: starts at main, not the old task branch" "$(git -C "$r" rev-parse main)" "$(git -C "$r" rev-parse HEAD)"
check "checkout task: no .worktrees" no "$([ -e "$r/.worktrees" ] && echo yes || echo no)"
echo t > "$r/tr"; git -C "$r" add tr; echo x > "$r/f.txt"
check "dirty checkout is refused" "uncommitted changes" "$( (task_workdir "$r" c2 0) 2>&1 | grep -o 'uncommitted changes' || true)"
check "refused task leaves the branch alone" "agent/c1" "$(git -C "$r" rev-parse --abbrev-ref HEAD)"
check "dirty checkout still allows --worktree" "$r/.worktrees/c3" "$(task_workdir "$r" c3 1 && echo "$WORKDIR")"
check "worktree task: own branch in the worktree" "agent/c3" "$(git -C "$r/.worktrees/c3" rev-parse --abbrev-ref HEAD)"
git -C "$r" rm -q -f --cached tr; rm "$r/tr"
check ".worktrees is not a change in the checkout" "?? f.txt" "$(git -C "$r" status --porcelain)"
check "untracked files alone do not block a task, and stay" "agent/c9 x" "$(task_workdir "$r" c9 0 && git -C "$r" rev-parse --abbrev-ref HEAD) $(cat "$r/f.txt")"
rm "$r/f.txt"; git -C "$r" switch -q -C has main; echo of-branch > "$r/f.txt"; echo k > "$r/keep.me"; git -C "$r" add f.txt keep.me; g commit -q -m files; git -C "$r" switch -q agent/c1
echo x > "$r/f.txt"; echo mine > "$r/keep.me"; echo keep.me >> "$r/.git/info/exclude"
check "untracked and ignored files the branch would overwrite block" "f.txt keep.me agent/c1 x mine" "$( (task_workdir "$r" c10 0 has) 2>&1 | sed -n 's/.*would overwrite: \(.*\);.*/\1/p') $(git -C "$r" rev-parse --abbrev-ref HEAD) $(cat "$r/f.txt" "$r/keep.me" | tr '\n' ' ' | sed 's/ $//')"
check "a branch refused for them is not left behind" "" "$(git -C "$r" branch --list agent/c10)"
rm "$r/f.txt" "$r/keep.me"
td="$AGENT_HUB_HOME/tasks/demo/c1"; mkdir -p "$td"; printf 'PROJECT=demo\nWORKDIR=%s\n' "$r" > "$td/meta"
check "second task in the same checkout is refused" "already working" "$( (running_tasks() { echo "$td"; }; task_workdir "$r" c4 0) 2>&1 | grep -o 'already working' || true)"
check "task in a subfolder of a running task's folder is refused" "already working" "$( (running_tasks() { echo "$td"; }; mkdir -p "$r/sub"; task_workdir "$r/sub" c5 0) 2>&1 | grep -o 'already working' || true)"
rmdir "$r/sub"
printf 'PROJECT=demo\nWORKDIR=%s\n' "$r/.worktrees/c3" > "$td/meta"
check "running --worktree task does not block the checkout" "agent/c6" "$( (running_tasks() { echo "$td"; }; task_workdir "$r" c6 0 && git -C "$r" rev-parse --abbrev-ref HEAD) 2>&1)"
git -C "$r" switch -q agent/c1

# reply and --from, on a finished task whose checkout moved on.
printf 'PROJECT=demo\nWORKDIR=%s\nBRANCH=agent/c1\nBASE=main\n' "$r" > "$td/meta"; echo 0 > "$td/exit"
g commit -q --allow-empty -m "task work"; g switch -q main
printf '%s\n' '{"type":"system","subtype":"init","session_id":"s-c1"}' > "$td/log.jsonl"
check "reply without the session file is refused with --from hint" "--from c1" "$( (launch() { :; }; cmd_reply c1 more) 2>&1 | grep -o -- '--from c1' || true)"
mkdir -p "$AGENT_HUB_HOME/sessions/demo/-x"; : > "$AGENT_HUB_HOME/sessions/demo/-x/s-c1.jsonl"
check "reply switches the checkout back to the task branch" "agent/c1" "$( (launch() { :; }; cmd_reply c1 more) >/dev/null; git -C "$r" rev-parse --abbrev-ref HEAD)"
git -C "$r" switch -q main
check "--from a task: new branch cut from its branch" "$(git -C "$r" rev-parse agent/c1)" "$(task_workdir "$r" c7 0 agent/c1 && echo "$BASE" >/dev/null && git -C "$r" rev-parse HEAD)"
check "--from a task: own new branch" "agent/c7" "$(git -C "$r" rev-parse --abbrev-ref HEAD)"
check "--from a task: old branch untouched" "$(git -C "$r" rev-parse main)" "$(git -C "$r" rev-parse agent/c1~1)"
check "--from an unknown branch is refused" "no branch" "$( (task_workdir "$r" c8 0 agent/nope) 2>&1 | grep -o 'no branch' || true)"
rm -rf "$r" "$td" "$AGENT_HUB_HOME/sessions/demo/-x"

# Tasks fetch origin first: they start from the remote's latest commit and follow a changed default branch.
o="$(mktemp -d)"; git init -q --bare -b main "$o/remote.git"
up="$o/up"; u() { git -C "$up" -c user.name=t -c user.email=t@t "$@"; }
git clone -q "$o/remote.git" "$up" 2>/dev/null; u switch -q -c main; u commit -q --allow-empty -m one; u push -q origin main 2>/dev/null
r="$o/clone"; git clone -q "$o/remote.git" "$r"
u commit -q --allow-empty -m two; u push -q origin main 2>/dev/null   # the clone is now behind
task_workdir "$r" s1 0
check "sync: task starts at the remote's latest commit" "$(u rev-parse main)" "$(git -C "$r" rev-parse HEAD)"
check "sync: local default branch fast-forwarded" "$(u rev-parse main)" "$(git -C "$r" rev-parse main)"
check "sync: task branch has no upstream" "" "$(git -C "$r" for-each-ref --format='%(upstream)' refs/heads/agent/s1)"
u switch -q -c develop; u commit -q --allow-empty -m dev; u push -q origin develop 2>/dev/null
git -C "$o/remote.git" symbolic-ref HEAD refs/heads/develop   # default branch changed on the remote
git -C "$r" switch -q main
task_workdir "$r" s2 1
check "sync: follows a changed default branch" "develop" "$BASE"
check "sync: missing local default branch is created" "$(u rev-parse develop)" "$(git -C "$r" rev-parse develop)"
check "sync: worktree task starts at it" "$(u rev-parse develop)" "$(git -C "$r/.worktrees/s2" rev-parse HEAD)"
git -C "$r" remote set-url origin "$o/gone.git"
check "sync: unreachable origin only warns" "could not fetch" "$( (task_workdir "$r" s3 1) 2>&1 >/dev/null | grep -o 'could not fetch' || true)"
check "sync: unreachable origin still starts the task" "develop" "$(task_workdir "$r" s4 1 2>/dev/null && echo "$BASE")"
rm -rf "$o"

# Issues named in a task's prompts (image/hooks/pr-check acts on them).
td="$(mktemp -d)"
printf '## 2026-12-23\nFix #12 and (acme/api#7), see https://github.com/acme/web/issues/9#issuecomment-1. #12 again, color #fff, a&#39;b, x#3\n' > "$td/prompts.log"
check "task issues: forms, once each" "#12 acme/api#7 acme/web#9" "$(task_issues "$td")"
echo 'rename the helper' > "$td/prompts.log"; check "task issues: none" "" "$(task_issues "$td")"
echo 'Review client PR #231, #232와 #90 for issue #12' > "$td/prompts.log"; check "task issues: pull requests left out" "#12" "$(task_issues "$td")"
echo MERGE=1 > "$td/meta"; echo 'Merge #5 and acme/web PR #6. 이슈 #13, Refs acme/api#7' > "$td/prompts.log"
check "task issues: merge task, bare numbers are pull requests" "#13 acme/api#7" "$(task_issues "$td")"

# Context size: the main agent's last answer, from the end of the log.
as() { jq -nc --argjson p "$1" --argjson i "$2" --argjson r "$3" --argjson c "$4" '{type: "assistant", parent_tool_use_id: $p, message: {usage: {input_tokens: $i, cache_read_input_tokens: $r, cache_creation_input_tokens: $c, output_tokens: 9}}}'; }
{ as null 5 1000 2000; as null 6 180000 4000; as '"tu1"' 1 9000 0; echo '{"type":"user","text":"\"usage\" of input"}'; as null 0 0 0; } > "$td/log.jsonl"
check "context: input and cache tokens, main agent only, no empty answers" 184k "$(task_context "$td")"
{ as null 1 70000 0; head -c 400000 /dev/zero | tr '\0' 'x' | jq -Rc '{type: "user", text: .}'; } > "$td/log.jsonl"
check "context: found before a long tail" 70k "$(task_context "$td")"
echo '{"type":"thread.started"}' > "$td/log.jsonl"; check "context: unknown" - "$(task_context "$td")"

# The report a Stop hook interrupted stays in the result.
ev() { jq -nc --arg t "$1" --arg i "$2" --arg x "$3" '{type: $t, message: {id: $i, content: [{type: "text", text: $x}]}, parent_tool_use_id: null}'; }
{ echo '{"type":"system","subtype":"init"}'; ev assistant m0 "old report"; ev user u "Stop hook feedback:
x"; echo '{"type":"result","result":"old"}'
  echo '{"type":"system","subtype":"init"}'; ev assistant m1 "full"; ev assistant m1 "report"; ev user u "Stop hook feedback:
add a row"; ev assistant m2 "row added"; echo '{"type":"result","result":"row added"}'; } > "$td/log.jsonl"
check "task result: report before the hook, last run only" "full||report||--- after a stop hook:||row added|" "$(task_result "$td" | tr '\n' '|')"
{ echo '{"type":"system","subtype":"init"}'; ev assistant m1 "done"; echo '{"type":"result","result":"done"}'; } > "$td/log.jsonl"
check "task result: no hook, unchanged" "done" "$(task_result "$td")"
# Paused: told to stop at the context limit (image/hooks/context-stop) and work is left.
rep() { { echo '{"type":"system","subtype":"init"}'; ev assistant m1 "$1"; [ -z "${2:-}" ] || { ev user u "Stop hook feedback:
add a row"; ev assistant m2 "$2"; }; jq -nc --arg r "${2:-$1}" '{type: "result", is_error: false, result: $r}'; } > "$td/log.jsonl"; }
echo 0 > "$td/exit"; echo PROJECT=demo > "$td/meta"
rep "All good. Left: x"; check "paused: not without a notice" "done" "$(task_state "$td")"
echo '180 152345' > "$td/context"
rep "Did A.
**Left:** docs/plans/a.md, step 3"; check "paused: work is left" "paused docs/plans/a.md, step 3" "$(task_state "$td") $(task_left "$td")"
rep "Left: docs/plans/a.md, step 3" "row added"; check "paused: also when a stop hook made it go on" "paused" "$(task_state "$td")"
rep "Did it.
Left: nothing"; check "paused: complete is done" "done" "$(task_state "$td")"
rep "Did it."; check "paused: a report that does not say is not done" "paused" "$(task_state "$td")"
echo 1 > "$td/exit"; check "paused: a failed run is failed" failed "$(task_state "$td")"
mkdir -p "$HUB/tasks/demo/pz"; echo 0 > "$td/exit"; cp "$td"/* "$HUB/tasks/demo/pz/"
check "status: says how to go on" 1 "$(cmd_status pz | grep -c -- 'proj task demo --from pz')"; rm -rf "$HUB/tasks/demo/pz"
rm -rf "$td"

# transcript.md is built from Claude Code's session files ($HUB/sessions/<project>/, bind-mounted .claude/projects).
td="$AGENT_HUB_HOME/tasks/demo/tr1"; mkdir -p "$td"; printf 'PROJECT=demo\n' > "$td/meta"
printf '%s\n' '{"type":"system","subtype":"init","session_id":"S1"}' '{"type":"system","subtype":"init","session_id":"S1"}' > "$td/log.jsonl"
sd="$AGENT_HUB_HOME/sessions/demo/-Users-x-demo"; mkdir -p "$sd/S1/subagents"
cat > "$sd/S1.jsonl" <<'EOF'
{"type":"api-request","sessionId":"S1","timestamp":"2026-11-19T01:00:00.000Z","params":"SECRET-REQUEST"}
{"type":"user","sessionId":"S1","uuid":"u1","timestamp":"2026-11-19T01:00:01.123Z","isSidechain":false,"message":{"role":"user","content":"fix the bug"}}
{"type":"assistant","sessionId":"S1","uuid":"a1","timestamp":"2026-11-19T01:00:05.000Z","isSidechain":false,"message":{"content":[{"type":"thinking","thinking":"hidden thoughts"},{"type":"text","text":"Looking. key sk-ant-oat01-AbC_123-xyz"},{"type":"tool_use","id":"tu1","name":"Bash","input":{"command":"env\nls"}}]}}
{"type":"user","sessionId":"S1","uuid":"u2","timestamp":"2026-11-19T01:00:06.000Z","isSidechain":false,"message":{"content":[{"type":"tool_result","tool_use_id":"tu1","content":"PATH=/bin\nGH_TOKEN=ghp_abcdef123456\nHOME=/home/node\nFOO=1"}]}}
{"type":"assistant","sessionId":"S1","uuid":"a2","timestamp":"2026-11-19T01:00:07.000Z","isSidechain":false,"message":{"content":[{"type":"tool_use","id":"tu2","name":"Agent","input":{"subagent_type":"Explore","description":"find callers","prompt":"find callers of foo"}}]}}
{"type":"user","sessionId":"S1","uuid":"u3","timestamp":"2026-11-19T01:00:20.000Z","isSidechain":false,"toolUseResult":{"agentId":"ag1","status":"completed"},"message":{"content":[{"type":"tool_result","tool_use_id":"tu2","content":[{"type":"text","text":"foo is called in bar.rs"}]}]}}
{"type":"user","sessionId":"S1","uuid":"u4","timestamp":"2026-11-19T02:00:00.000Z","isSidechain":false,"message":{"role":"user","content":"now add a test, token github_pat_11AAbb_cc"}}
EOF
cat > "$sd/S1/subagents/agent-ag1.jsonl" <<'EOF'
{"type":"user","sessionId":"S1","agentId":"ag1","uuid":"s1","timestamp":"2026-11-19T01:00:08.000Z","isSidechain":true,"message":{"role":"user","content":"find callers of foo"}}
{"type":"assistant","sessionId":"S1","agentId":"ag1","uuid":"s2","timestamp":"2026-11-19T01:00:09.000Z","isSidechain":true,"message":{"content":[{"type":"tool_use","id":"tu3","name":"Grep","input":{"pattern":"foo("}}]}}
{"type":"assistant","sessionId":"S1","agentId":"ag1","uuid":"s3","timestamp":"2026-11-19T01:00:10.000Z","isSidechain":true,"message":{"content":[{"type":"text","text":"foo is called in bar.rs"}]}}
EOF
printf '%s\n' '{"type":"user","sessionId":"OTHER","uuid":"o1","timestamp":"2026-11-19T01:00:02.000Z","message":{"content":"another task"}}' > "$sd/OTHER.jsonl"
t="$(TZ=Asia/Seoul transcript_md "$td")"
check "transcript: prompt with local date and time" 1 "$(printf '%s\n' "$t" | grep -c '2026-11-19 10:00:01 · user')"
check "transcript: main agent text" 1 "$(printf '%s\n' "$t" | grep -c '^Looking')"
check "transcript: tool call on one line" 1 "$(printf '%s\n' "$t" | grep -c '→ Bash: env ls')"
check "transcript: subagent named by type and description" 3 "$(printf '%s\n' "$t" | grep -c '· subagent Explore (find callers)')"
check "transcript: subagent tool call" 1 "$(printf '%s\n' "$t" | grep -c '→ Grep: foo(')"
check "transcript: ordered by time" "fix the bug|Looking|find callers of foo|now add a test" \
  "$(printf '%s\n' "$t" | grep -oE '^(fix the bug|Looking|find callers of foo|now add a test)' | paste -sd '|' -)"
check "transcript: tool result marked as tool" 1 "$(printf '%s\n' "$t" | grep -c "10:00:20 · tool")"
check "transcript: short tool result kept" 1 "$(printf '%s\n' "$t" | grep -c "← foo is called in bar.rs")"
check "transcript: long tool result (env dump) dropped" 0 "$(printf '%s\n' "$t" | grep -c 'HOME=/home/node')"
check "transcript: tokens redacted" 0 "$(printf '%s\n' "$t" | grep -cE 'sk-ant-oat|ghp_abc|github_pat_11')"
check "transcript: redaction marker" 2 "$(printf '%s\n' "$t" | grep -c '\[REDACTED\]')"
# Exact values of the project's secrets, whatever their format; also where the text is cut at 160 characters.
sf0="$(settings_file demo)"; for f in "$(env_file demo)" "$sf0"; do [ ! -f "$f" ] || cp "$f" "$f.bak"; done
mkdir -p "$AGENT_HUB_HOME/github"
printf 'GIT_AUTHOR_NAME=someone-long-name\nFAKE_SECRET="odd-value-0123456789"\n' > "$AGENT_HUB_HOME/github/git.env"
mkdir -p "$AGENT_HUB_HOME/accounts/tracc"; printf 'tok-a-0123456789' > "$AGENT_HUB_HOME/accounts/tracc/claude.token"; printf 'tok-b-0123456789' > "$AGENT_HUB_HOME/github/gh.token"   # no newline
echo '{"env":{"PLUG_API_KEY":"plug-value-0123456789","MODE":"not-a-secret-value"}}' > "$sf0"
pad="$(printf 'p%.0s' $(seq 1 150))"
jq -nc --arg a "Exit code 1 tok-a-0123456789 tok-b-0123456789 odd-value-0123456789 plug-value-0123456789 someone-long-name not-a-secret-value" --arg b "$pad odd-value-0123456789" \
  '{type:"user",sessionId:"S1",timestamp:"2026-11-19T03:00:00.000Z"} + ({uuid:"x1",message:{content:[{type:"tool_result",tool_use_id:"t",content:$a}]}}, {uuid:"x2",message:{content:[{type:"tool_result",tool_use_id:"t",content:$b}]}})' > "$sd/S1b.jsonl"
cp "$td/meta" "$td/meta.bak"; echo ACCOUNT=tracc >> "$td/meta"
t2="$(TZ=Asia/Seoul transcript_md "$td")"; mv "$td/meta.bak" "$td/meta"
check "transcript: exact secret values redacted, others kept" 1 "$(printf '%s\n' "$t2" | grep -cxF '← Exit code 1 [REDACTED] [REDACTED] [REDACTED] [REDACTED] someone-long-name not-a-secret-value')"
check "transcript: no part of a cut secret" 0 "$(printf '%s\n' "$t2" | grep -c 'p odd-')"
rm -rf "$sd/S1b.jsonl" "$AGENT_HUB_HOME/accounts/tracc" "$AGENT_HUB_HOME/github" "$sf0"
for f in "$(env_file demo)" "$sf0"; do [ ! -f "$f.bak" ] || mv "$f.bak" "$f"; done
check "transcript: no thinking, api requests, or other sessions" 0 "$(printf '%s\n' "$t" | grep -cE 'hidden thoughts|SECRET-REQUEST|another task')"
check "transcript: proj transcript writes the file" yes "$(cmd_transcript tr1 >/dev/null && [ -s "$td/transcript.md" ] && echo yes || echo no)"
echo 0 > "$td/exit"; rm "$td/transcript.md"
check "transcript: status and wait do not build it" no "$( (status_list demo; cmd_status tr1; cmd_wait tr1) >/dev/null; [ -e "$td/transcript.md" ] && echo yes || echo no)"
check "transcript: missing sessions is an error" "no session records" "$( (rm -rf "$AGENT_HUB_HOME/sessions"; cmd_transcript tr1) 2>&1 | grep -o 'no session records' || true)"
rm -rf "$td"

check "task refuses an unknown option" "unknown option: --here" "$( (cmd_task demo --here hi) 2>&1 | grep -o 'unknown option: --here' || true)"

check "task --model needs a value" "--model takes" "$( (cmd_task demo --model) 2>&1 | grep -o -- '--model takes' || true)"
check "task --model does not take the next option" "--model takes" "$( (cmd_task demo --model --worktree hi) 2>&1 | grep -o -- '--model takes' || true)"
check "task --codex refuses a Claude model" "takes a Codex model" "$( (cmd_task demo --codex --model opus hi) 2>&1 | grep -o 'takes a Codex model' || true)"
check "task --effort goes with --codex only" "goes with --codex only" "$( (cmd_task demo --effort high hi) 2>&1 | grep -o 'goes with --codex only' || true)"
# --model is kept in the task's meta: its launches (also replies) use it, else the project's model, else none.
w="$(mktemp -d)"; cp "$(env_file demo)" "$w/env.bak"; set_var demo PROJECT_DIR "$w"
( can_launch() { :; }; launch() { cp "$1/meta" "$w/meta.out"; rm -rf "$1"; }; cmd_task demo --model opus hi )
check "task --model is recorded in meta" opus "$(sed -n 's/^MODEL=//p' "$w/meta.out")"
( can_launch() { :; }; launch() { cp "$1/meta" "$w/meta.out"; rm -rf "$1"; }; cmd_task demo hi )
check "no repository: no starting commit" "" "$(sed -n 's/^SHA=//p' "$w/meta.out")"
check "task without --model records none" "" "$(sed -n 's/^MODEL=//p' "$w/meta.out")"
launched_model() { # launched_model <task model> <project model> [session]: the --model that reaches claude
  local t="$w/m1"; mkdir -p "$t"; printf 'PROJECT=demo\nWORKDIR=%s\n' "$w" > "$t/meta"; echo hi > "$t/prompt.txt"
  [ -z "$1" ] || echo "MODEL=$1" >> "$t/meta"
  set_var demo MODEL "$2"
  ( can_launch() { :; }; refresh_harness() { :; }; refresh_refs() { :; }
    ensure_up() { :; }; ensure_settings() { :; }; image_stale() { :; }
    docker() { while [ $# -gt 0 ]; do [ "$1" != --model ] || echo "$2" > "$w/model.out"; shift; done; }
    rm -f "$w/model.out"; launch "$t" ${3:+"$3"} >/dev/null )
  cat "$w/model.out" 2>/dev/null || true
}
check "launch: the task's model wins over the project's" opus "$(launched_model opus haiku)"
check "launch: a reply keeps the task's model" opus "$(launched_model opus haiku s-1)"
check "launch: else the project's model" haiku "$(launched_model "" haiku)"
check "launch: else no --model" "" "$(launched_model "" "")"
printf '%s\n' '{"type":"system","subtype":"init","model":"claude-a"}' '{"type":"system","subtype":"init","model":"claude-b"}' > "$w/log.jsonl"
check "task model: what the last run reported" claude-b "$(task_model "$w")"
cp "$w/env.bak" "$(env_file demo)"; rm -rf "$w"
# A deleted --repo folder (or project folder) stops the task before any container work, naming the folder.
w="$(mktemp -d)"; git init -q "$w/shop"; cp "$(env_file demo)" "$w/env.bak"; set_var demo PROJECT_DIR "$w"
check "task with a deleted --repo folder names it" "no folder commerce in demo" "$( (cmd_task demo --repo commerce hi) 2>&1 | grep -o 'no folder commerce in demo' || true)"
check "that error lists the repos left" "repos: shop" "$( (cmd_task demo --repo commerce hi) 2>&1 | grep -o 'repos: shop' || true)"
check "task with a deleted --repo folder starts nothing" "" "$(ls "$AGENT_HUB_HOME/tasks/demo" | grep -v '^[a-z]' || true)"
set_var demo PROJECT_DIR "$w/gone"
check "task in a deleted project folder is refused" "is gone" "$( (cmd_task demo hi) 2>&1 | grep -o 'is gone' || true)"
check "ls shows a deleted project folder as gone" gone "$(cmd_ls | awk '$1 == "demo" {print $2}')"
cp "$w/env.bak" "$(env_file demo)"; rm -rf "$w"

# The starting commit is recorded and reaches the hooks with the branch, the same one on a reply.
w="$(mktemp -d)"; g() { git -C "$w" -c user.name=t -c user.email=t@t "$@"; }; git init -q -b main "$w"; g commit -q --allow-empty -m a; first="$(g rev-parse HEAD)"
cp "$(env_file demo)" "$w.env"; set_var demo PROJECT_DIR "$w"; mkdir -p "$HUB/sessions/demo/-s"; : > "$HUB/sessions/demo/-s/s-sha.jsonl"
envs() { ( can_launch() { :; }; refresh_harness() { :; }; refresh_refs() { :; }; ensure_up() { :; }; ensure_settings() { :; }; image_stale() { :; }
  docker() { while [ $# -gt 0 ]; do case "$1" in AGENT_HUB_TASK_SHA=*|AGENT_HUB_TASK_BRANCH=*|AGENT_HUB_ALLOW_MERGE=*) printf '%s ' "${1#AGENT_HUB_}" >&3 ;; esac; shift; done; }
  "$@" 3>"$w.envs" >"$w.out"; sed 's/ $//' "$w.envs" ); }
o="$(envs cmd_task demo hi)"; id="$(sed 's/ .*//' "$w.out")"; td="$HUB/tasks/demo/$id"
check "task: starting commit and branch go to the hooks" "TASK_SHA=$first TASK_BRANCH=agent/$id" "$o"
g commit -q --allow-empty -m work; echo '{"type":"system","subtype":"init","session_id":"s-sha"}' > "$td/log.jsonl"; echo 0 > "$td/exit"
check "reply: still the starting commit" "TASK_SHA=$first TASK_BRANCH=agent/$id" "$(envs cmd_reply "$id" more)"
sed '/^SHA=/d' "$td/meta" > "$w.meta"; cp "$w.meta" "$td/meta"; echo 0 > "$td/exit"
check "reply to a task from before: where its branch started" "TASK_SHA=$first TASK_BRANCH=agent/$id" "$(envs cmd_reply "$id" more)"
cp "$w.env" "$(env_file demo)"; rm -rf "$w" "$w".* "$td" "$HUB/sessions/demo/-s"

# Accounts: every run gets its Claude token and Codex login; without --account the least used one.
w="$(mktemp -d)"; cp "$(env_file demo)" "$w/env.bak"
for a in one two; do mkdir -p "$HUB/accounts/$a"; printf "tok-$a" > "$HUB/accounts/$a/claude.token"; done
use() { mkdir -p "$HUB/usage"; printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"allowed"}}}}\n' "$2" "$(( $(date +%s) + 3600 ))" > "$HUB/usage/$1.jsonl"; }
use one 0.10; use two 0.05; set_var demo PROJECT_DIR "$w"
stubs() { usage_probe() { :; }; refresh_harness() { :; }; refresh_refs() { :; }; ensure_settings() { :; }; image_stale() { :; }
  dc() { echo "dc $*" >> "$w/dc.out"; }
  docker() { case "$*" in *Mounts*) [ -z "${OLD:-}" ] || echo /home/node/.codex ;; inspect*) echo true ;; "exec -d "*) echo "${CLAUDE_CODE_OAUTH_TOKEN:-none}|$*" > "$w/exec.out" ;; esac; }; }
ran() { sed -n '1s/|.*//p' "$w/exec.out"; }
has() { grep -c -- "$1" "$w/exec.out" || true; }
( stubs; cmd_task demo hi ) > "$w/out" 2>/dev/null; id="$(sed 's/ .*//' "$w/out")"; td="$HUB/tasks/demo/$id"
check "task: the least used account, named in the answer" "tok-two two 1" "$(ran) $(meta "$td" ACCOUNT) $(grep -c 'account two' "$w/out")"
check "task: token value not on the command line" 0 "$(sed '1s/^[^|]*|//' "$w/exec.out" | grep -c tok-two || true)"
check "task: gets the context limit" 1 "$(has AGENT_HUB_CONTEXT_MAX=200000)"
check "task: no Codex login, no CODEX_HOME" 0 "$(has CODEX_HOME)"
echo 0 > "$td/exit"; use two 0.5; printf '%s\n' '{"type":"system","subtype":"init","session_id":"s-acc"}' > "$td/log.jsonl"
mkdir -p "$HUB/sessions/demo/-a"; : > "$HUB/sessions/demo/-a/s-acc.jsonl"
( stubs; cmd_reply "$id" more ) >/dev/null
check "reply stays on the task's account, however used" "tok-two two" "$(ran) $(meta "$td" ACCOUNT)"
echo 0 > "$td/exit"
check "reply to an account without a token is refused" "has no Claude token" "$( (stubs; cmd_reply "$id" --account nope more) 2>&1 | grep -o 'has no Claude token' || true)"
check "and the task stays on its account" "two more" "$(task_account "$td") $(cat "$td/prompt.txt")"
mkdir -p "$HUB/helpers/codex/c1"; echo '{}' > "$HUB/helpers/codex/c1/auth.json"
( stubs; cmd_reply "$id" --account one more ) >/dev/null
check "reply --account: that one from now on, with the Codex login" "tok-one one one 1" "$(ran) $(meta "$td" ACCOUNT) $(task_account "$td") $(has 'CODEX_HOME=/var/agent-hub/codex/c1')"
printf 'PROJECT=demo\nACCOUNT=one\nACCOUNT=two\n' > "$w/meta"; check "a task from before: its last run's account" two "$(task_account "$w")"
echo 0 > "$td/exit"
check "--account needs a value" "--account takes" "$( (stubs; cmd_task demo --account --worktree hi) 2>&1 | grep -o -- '--account takes' || true)"
( stubs; cmd_task demo --codex --account c1 hi ) > "$w/out"; cx="$HUB/tasks/demo/$(sed 's/ .*//' "$w/out")"
check "--codex --account: that Codex account, no Claude token" "none codex:c1 1" "$(ran) $(run_account "$cx") $(has 'CODEX_HOME=/var/agent-hub/codex/c1')"
check "--codex: an unknown account" "no codex account nope" "$( (stubs; cmd_task demo --codex --account nope hi) 2>&1 | grep -o 'no codex account nope' || true)"
( stubs; cmd_shell demo --account one ) 2>/dev/null; check "shell: an unknown account is refused" "has no Claude token" "$( (stubs; cmd_shell demo --account nope) 2>&1 | grep -o 'has no Claude token' || true)"

# A container from when a project had an account: re-created, but never under a running task.
rm -f "$w/dc.out"; rm -rf "$cx"
o="$( (stubs; OLD=1; running_tasks() { echo "$td"; }; cmd_task demo hi) 2>&1)" && rc=0 || rc=$?
check "old container with a running task: refused, nothing re-created" "75 yes no" "$rc $(printf '%s' "$o" | grep -q 're-created once' && echo yes) $([ -e "$w/dc.out" ] && echo yes || echo no)"
check "nor by proj up" 75 "$( (stubs; OLD=1; running_tasks() { echo "$td"; }; cmd_up demo) >/dev/null 2>&1 && echo 0 || echo $?)"
( stubs; OLD=1; running_tasks() { :; }; cmd_task demo hi ) >/dev/null 2>&1
check "old container, nothing running: re-created" "dc demo up -d --quiet-pull" "$(cat "$w/dc.out")"
printf 'PROJECT_NAME=demo\nACCOUNT=one\nACCOUNT_DIR=/x\nCONTAINER_ACCOUNT=two\nIMAGE=x\n' > "$(env_file demo)"
( docker() { :; }; dc demo up -d ) >/dev/null 2>&1; check "its account lines go from the project file" "PROJECT_NAME=demo IMAGE=x" "$(tr '\n' ' ' < "$(env_file demo)" | sed 's/ $//')"
check "compose: every variable it needs is set by proj" "" "$(for v in $(grep -oE '\$\{[A-Z_]+:\?\}' "$REPO_DIR/compose/project.yml" | tr -d '${:?}' | sort -u); do grep -qE "(^|[^A-Z_])$v=" "$REPO_DIR"/lib/core.sh "$REPO_DIR"/lib/projects.sh || echo "$v"; done)"
check "profile: the run's Claude token stays" x "$(CLAUDE_CODE_OAUTH_TOKEN=x sh -c '. "$1"; echo "$CLAUDE_CODE_OAUTH_TOKEN"' sh "$REPO_DIR/image/profile.sh")"
cp "$w/env.bak" "$(env_file demo)"; rm -rf "$w"

finish
