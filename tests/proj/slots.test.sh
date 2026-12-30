#!/bin/bash
# lib/slots.sh. Alone: bash tests/proj.test.sh slots
. "$(dirname "$0")/setup.sh"

T="$HUB/tasks/demo"; future=$(( $(date +%s) + 3600 )); past=$(( $(date +%s) - 60 ))
for a in one two three; do mkdir -p "$HUB/accounts/$a"; echo "tok-$a" > "$HUB/accounts/$a/claude.token"; done
mkdir "$HUB/accounts/notoken"
limits() { # limits <5h> <7d> [5h reset]: one rate-limit event
  printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":%s,"resetsAt":%s,"status":"allowed"},"seven_day":{"utilization":%s,"resetsAt":%s,"status":"allowed"}}}}\n' "$1" "${3:-$future}" "$2" "$future"; }
at() { mkdir -p "$HUB/usage"; limits "$2" "$3" > "$HUB/usage/$1.jsonl"; }   # at <account> <5h> <7d>: its usage now
says() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

# Size
check "size: large for opus, small otherwise" "large large small small" "$(model_size opus) $(model_size claude-opus-5-6) $(model_size sonnet) $(model_size '')"
mkdir -p "$T/s1"; printf 'PROJECT=demo\nMODEL=opus\n' > "$T/s1/meta"; o="$(task_size "$T/s1")"; echo SIZE=small >> "$T/s1/meta"
check "size: a task from before by its model, else what was recorded" "large small" "$o $(task_size "$T/s1")"; rm -r "$T/s1"
check "large slots: default, per account, nonsense" "1 2 3 1" "$(LARGE_SLOTS=1 large_slots one) $(LARGE_SLOTS="1 one=2" large_slots one) $(LARGE_SLOTS="one=2 3" large_slots two) $(LARGE_SLOTS=x large_slots one)"

# What a task used: the rise of each window, from 0 again after a reset.
d="$T/u1"; mkdir -p "$d"; { limits 0.80 0.10 "$past"; limits 0.90 0.11 "$past"; limits 0.05 0.12; limits 0.15 0.14; } > "$d/log.jsonl"
check "use of a task, over a reset" "0.25 0.04" "$(log_usage "$d" | awk '{printf "%.2f %.2f", $1, $2}')"
echo '{"type":"user"}' > "$d/log.jsonl"; check "use: a log without limits says nothing" "" "$(log_usage "$d")"; rm -r "$d"

# History: read once per task; Codex and moved tasks teach nothing.
fin() { # fin <id> <account> <size> <5h share> <end yyyymmddHHMM.SS>
  mkdir -p "$T/$1"; printf 'PROJECT=demo\nACCOUNT=%s\nSIZE=%s\n' "$2" "$3" > "$T/$1/meta"; { limits 0 0; limits "$4" 0.02; } > "$T/$1/log.jsonl"; echo 0 > "$T/$1/exit"; touch -t "$5" "$T/$1/exit"; }
n=0; for u in 0.10 0.50 0.20 0.30 0.40; do n=$((n + 1)); fin "26120$n-100000-0001" one large "$u" "2026120${n}1100.00"; done
usage_history 100 2>/dev/null
check "typical use: median of 5" "0.3 0.02" "$(typical_use one large)"
check "typical use: another account without its own takes all" "0.3 0.02" "$(typical_use two large)"
check "typical use: too few tasks of that size" "" "$(typical_use one small)"
fin 261206-100000-0001 one large 0.90 202612061200.00; fin 261206-110000-0001 one small 0.90 202612061130.00
echo ACCOUNT=two >> "$T/261206-110000-0001/meta"; fin 261206-103000-0002 one small 0.9 202612061045.00
usage_history 100
check "typical use: tasks that overlapped do not count" "0.3 0.02" "$(typical_use one large)"
check "history: each task once" "8 8" "$(l="$(wc -l < "$HUB/usage/history.tsv")"; usage_history 100; echo $l $(wc -l < "$HUB/usage/history.tsv"))"

# Room: places and limits.
run() { # run <id> <account> <size>: a running task, as slot_users prints it
  mkdir -p "$T/$1"; printf 'PROJECT=demo\nACCOUNT=%s\nSIZE=%s\n' "$2" "$3" > "$T/$1/meta"; printf '%s %s demo %s\n' "$2" "$3" "$1"; }
at one 0.10 0.10; at two 0.10 0.10; at three 0.95 0.10
R="$(run r1 one large)"
check "one large task per account" "a large task is already running there: r1 (demo)" "$(room one large "$R")"
check "a second place when configured" "" "$(LARGE_SLOTS="1 one=2" room one large "$R")"
check "a small task goes next to a large one" "" "$(room one small "$R")"
at one 0.55 0.10
check "running tasks' coming use counts: 55 + 30 + nothing known fits" "" "$(room one small "$R")"
at one 0.65 0.10
check "65 + 30 is over 90" yes "$(says "$(room one small "$R")" 'its 5-hour limit is at 65%, with the tasks about 95% (limit 90%)')"
{ limits 0.40 0.1; limits 0.65 0.1; } > "$T/r1/log.jsonl"
check "what it used already is taken off: 65 + 5" "" "$(room one small "$R")"
at two 0.55 0.10; check "a new large task: 55 + 30" "" "$(room two large "")"
at two 0.65 0.10; check "a new large task: 65 + 30 is refused" yes "$(says "$(room two large "")" 'about 95%')"
check "at the limit already" yes "$(says "$(room three small "")" 'its 5-hour limit is at 95%')"
at two 0.05 0.05
check "an idle, hardly used account always takes a task" "" "$(USAGE_PLAN_MAX=0.2 room two large "")"

# A ceiling of its own for one account, and for one task.
check "ceiling: default, own, at most 98%, one task" "0.90 0.90 0.98 0.98 0.98" "$(plan_max two) $(USAGE_PLAN_MAX="0.90 one=0.98" plan_max two) $(USAGE_PLAN_MAX="0.90 one=0.98" plan_max one) $(USAGE_PLAN_MAX="0.9 one=1" plan_max one) $(OVER_LIMIT=1 plan_max two)"
hist="$(cat "$HUB/usage/history.tsv")"
for i in 1 2 3 4 5 6 7 8 9 10; do printf 'h%s\ttwo\tsmall\t2501%02d000000\t2501%02d000001\t0.01\t%s\n' $i $i $i "$([ $i -lt 9 ] && echo 0.005 || echo 0.03)"; done > "$HUB/usage/history.tsv"
at two 0.10 0.93
check "ceiling: 93% is refused by default, allowed with its own or --over-limit" "yes||" "$(says "$(room two small "")" 'limit 90%')|$(USAGE_PLAN_MAX="0.90 two=0.98" room two small "")|$(OVER_LIMIT=1 room two small "")"
at two 0.10 0.96
check "ceiling: above the default it counts with what tasks need at most: 96 + 3" yes "$(says "$(OVER_LIMIT=1 room two small "")" 'about 99% (limit 98%)')"
at two 0.10 0.98; check "ceiling: never at 98%" yes "$(says "$(USAGE_MAX=1 OVER_LIMIT=1 room two small "")" 'its 7-day limit is at 98%')"
at two 0.10 0.93; : > "$HUB/usage/history.tsv"
check "ceiling: without figures the default stays" yes "$(says "$(OVER_LIMIT=1 room two small "")" 'limit 90%')"
printf '%s\n' "$hist" > "$HUB/usage/history.tsv"; at two 0.05 0.05

# take_place: the refusal helps to go on; places of starting projs count.
running_tasks() { echo "$T/r1"; }
MAX_TASKS=9; at one 0.10 0.10
o="$( (take_place one large demo) 2>&1)" && rc=0 || rc=$?
check "refused: exit 75, the holder, the free accounts" "75 yes yes no" "$rc $(says "$o" 'r1 (demo)') $(says "$o" '
  two  5h 5%') $(says "$o" '
  three')"
check "an account without a token is not offered" "no" "$(says "$o" notoken)"
check "a refused start takes no place" "" "$(ls "$HUB/slots")"
at one 0.97 0.1; o="$( (take_place one large demo) 2>&1)" && rc=0 || rc=$?
check "over the hard limit: exit 75 and the free accounts too" "75 yes" "$rc $(says "$o" "  two  5h 5%")"; at one 0.10 0.10
check "MAX_TASKS" yes "$(says "$( (MAX_TASKS=1; take_place two small demo) 2>&1 || true)" 'MAX_TASKS=1 tasks already running')"
running_tasks() { :; }
take_place two large demo; take_place two large demo
check "own place: launch may ask again" "two large demo" "$(cat "$HUB/slots/r.$$")"
sleep 30 & other=$!; mv "$HUB/slots/r.$$" "$HUB/slots/r.$other"
check "another proj's place counts" 75 "$( (take_place two large demo) >/dev/null 2>&1 && echo 0 || echo $?)"
kill "$other"; wait "$other" 2>/dev/null || true
check "a dead proj's place does not" "0 " "$( (take_place two large demo) >/dev/null 2>&1 && echo 0 || echo $?) $(ls "$HUB/slots" | grep "$other" || true)"
take_place two large demo; place_started t9; mv "$HUB/slots/r.$$" "$HUB/slots/r.99999999"
check "a started task holds its place until its pid is there" "two large demo t9" "$(slot_users | sed 's/ *$//')"
mkdir -p "$T/t9"; echo 0 > "$T/t9/exit"; check "but not once it ended" "" "$(slot_users)"
rm -r "$T/t9"; touch -t 202001010000 "$HUB/slots/r.99999999"; check "nor for ever" "" "$(slot_users; ls "$HUB/slots")"
ln -s 99999999 "$HUB/slots/lock"; slot_lock; check "a dead proj's lock is broken" "$$" "$(readlink "$HUB/slots/lock")"; slot_unlock

# Without an account: the one with room that is used least after this task.
pick() { (usage_probe() { echo "$1" >> "$HUB/asked"; }; take_place "" "$1" demo; echo "$PLACE_ACCOUNT") 2>&1; rm -f "$HUB/slots/r.$$"; }
at one 0.30 0.10; at two 0.20 0.10; at three 0.10 0.60
check "auto: the fullest limit counts, 5-hour or 7-day" two "$(pick small)"
check "auto: past the one with a large task" one "$(running_tasks() { echo "$T/r1"; }; echo ACCOUNT=two >> "$T/r1/meta"; pick large)"
check "auto: what the running task still needs counts" one "$(running_tasks() { echo "$T/r1"; }; at two 0.27 0.1; pick small)"
at one 0.95 0.1; at two 0.1 0.95; at three 0.91 0.1; o="$(pick small)"
check "auto: none has room, each with its reason" "yes yes yes" "$(says "$o" 'one  its 5-hour limit is at 95%') $(says "$o" 'two  its 7-day limit is at 95%') $(says "$o" 'Add --queue')"
at one 0.5 0.1; at two 0.4 0.1; at three 0.01 0.1; touch -t 202001010000 "$HUB/usage/three.jsonl"; rm -f "$HUB/asked"
check "auto: an account that does not answer comes last; only the choice is asked" "two three" "$(pick small) $(cat "$HUB/asked")"
check "auto: but it is used when nothing else has room" three "$(at one 0.95 0.1; at two 0.95 0.1; pick small)"
for a in one two three; do at "$a" 0.10 0.10; done

# Eight at the same moment, one place. Each is a process of its own, like hub chats.
cat > "$HUB/try.sh" <<EOF
. "$REPO_DIR/bin/proj"; running_tasks() { :; }; MAX_TASKS=99; take_place two large demo 2>/dev/null && echo got; sleep 3
EOF
check "eight at once: one gets the place" 1 "$(for _ in 1 2 3 4 5 6 7 8; do /bin/bash "$HUB/try.sh" & done | grep -c got)"
rm -rf "$T"/r1

# Whoever was queued earlier goes first, also before a task started directly.
waits() { mkdir -p "$HUB/queue/$1"; echo queued > "$HUB/queue/$1/state"; echo "$2" > "$HUB/queue/$1/account"; echo "$3" > "$HUB/queue/$1/out"; printf 'task\ndemo\n' > "$HUB/queue/$1/args"; }
start() { ( queue_kick() { :; }; usage_probe() { :; }; take_place "$1" small demo; echo "$PLACE_ACCOUNT" ) 2>&1 || true; rm -f "$HUB/slots/r.$$"; }
rm -f "$HUB"/slots/r.*; at one 0.1 0.1; at two 0.2 0.1; at three 0.3 0.1
waits q1-1 one "proj: no room for a large task on account one: x"
check "queue first: its account is refused, others are not, auto takes another" "yes two two codex:c" "$(says "$(start one)" 'q1-1 goes first: room on one') $(start two) $(start '') $(start codex:c)"
check "queue first: only for what was queued later" "one yes" "$(AGENT_HUB_QUEUE_ID=q1-1 start one) $(says "$(AGENT_HUB_QUEUE_ID=q2-1 start one)" 'q1-1 goes first')"
echo "proj: q0-1 goes first: room on one is what" > "$HUB/queue/q1-1/out"
check "queue first: one that waits behind another holds its account too" yes "$(says "$(start one)" 'q1-1 goes first')"
ln -s "$PPID" "$HUB/queue/runner"
check "a runner from before a git pull is not held up by its own entry" "" "$(queue_before)"; rm "$HUB/queue/runner"
waits q1-1 any "proj: no room for a large task on any account:"
check "queue first: waiting for any account" "yes yes" "$(says "$(start two)" 'q1-1 goes first') $(says "$(start '')" 'q1-1 goes first')"
waits q1-1 one "proj: MAX_TASKS=2 tasks already running"
check "queue first: waiting for one of the MAX_TASKS places" "yes yes" "$(says "$(start two)" 'q1-1 goes first') $(says "$(start codex:c)" 'q1-1 goes first')"
waits q1-1 one "proj: task t is already working in ~/x; wait for it"
check "waiting for a folder: holds only that checkout" "one q1-1  " "$(start one) $(queue_folder demo '') $(queue_folder demo sub) $(queue_folder other '')"
rm -r "$HUB/queue"

# The whole way through bin/proj with a fake docker: a task holds the account, the queued one starts after it.
mkdir "$HUB/bin" "$HUB/work"; unset -f running_tasks
cat > "$HUB/bin/docker" <<'EOF'
#!/bin/bash
# exec -d: the task "runs" as a sleep. Other execs run here. Everything else succeeds.
case "$1" in
  inspect) echo true ;;
  exec) if [ "$2" = -d ]; then
      while [ $# -gt 0 ]; do case "$1" in /var/agent-hub/tasks/*) t="$AGENT_HUB_HOME/tasks/demo/${1##*/}" ;; esac; shift; done
      sleep 60 >/dev/null 2>&1 & echo $! > "$t/pid"
      echo '{"type":"system","subtype":"init","session_id":"s-q"}' > "$t/log.jsonl"
    else shift 2; "$@"; fi ;;
esac
EOF
chmod +x "$HUB/bin/docker"
printf 'PROJECT_NAME=demo\nPROJECT_DIR=%s\nIMAGE=x\nPROFILE=dev\n' "$HUB/work" > "$(env_file demo)"
printf 'MAX_TASKS=9\nQUEUE_POLL=1\nWORKSPACE_ROOT=%s\nCLAUDE_BIN=/nonexistent\n' "$HUB" > "$HUB/config"
at one 0.1 0.1
# Only account one here: with more, the queued tasks would start at once.
rm -r "$HUB/accounts/two" "$HUB/accounts/three"
P() { PATH="$HUB/bin:$PATH" "$REPO_DIR/bin/proj" "$@"; }
first="$(P task demo --size large one 2>"$HUB/err" | sed 's/ .*//')"
check "a task starts and its size is recorded" large "$(meta "$T/$first" SIZE)"
o="$(P task demo --model opus two 2>&1)" && rc=0 || rc=$?
check "a second large one is refused, nothing left behind" "75 yes 1" "$rc $(says "$o" "$first (demo)") $(ls "$T" | grep -c "^$(date +%y%m%d)")"
o="$(P task demo --model opus --queue - <<< 'second
prompt' 2>&1)"; q="$(printf '%s\n' "$o" | sed -n 's/^queued as \(q[0-9-]*\):.*/\1/p')"
check "--queue: kept, listed by queue and status" "yes yes" "$(says "$(P queue)" "$q  queued  task demo  account any  second") $(says "$(P status)" "$q  queued")"
check "status of a project and of the id: waiting tasks too" "yes yes" "$(says "$(P status demo)" "$q  queued") $(says "$(P status "$q" nope)" "$q  queued")"
check "ls: a waiting task" "in queue any large" "$(P ls | sed -nE 's/^  - [^ ]+ +(in [a-z]+) +/\1 /p' | tr -s ' ' | paste -sd'|' -)"
check "a direct start waits behind it, even with a free place" "75 yes" "$(o="$(P task demo --model sonnet later 2>&1)" && rc=0 || rc=$?; echo "$rc $(says "$o" "$q goes first")")"
check "wait on a queued task: times out with the reason" "yes 3" "$(o="$(P wait "$q" 1)" && rc=0 || rc=$?; echo "$(says "$o" "still waits after 1s") $rc")"
kill "$(cat "$T/$first/pid")"; echo 0 > "$T/$first/exit"
i=0; while [ "$(queue_state "$q")" = queued ] && [ "$i" -lt 100 ]; do sleep 0.2; i=$((i + 1)); done
s="$(queue_state "$q")"; second="${s#started }"
check "it starts by itself when the first one ends" "yes opus large one" "$([ -f "$T/$second/meta" ] && echo yes || echo no) $(meta "$T/$second" MODEL) $(meta "$T/$second" SIZE) $(meta "$T/$second" ACCOUNT)"
check "with its whole prompt" "second|prompt|" "$(tr '\n' '|' < "$T/$second/prompt.txt")"
kill "$(cat "$T/$second/pid")"; echo 0 > "$T/$second/exit"
check "wait on the queue id then shows the task" yes "$(says "$(P wait "$q" 20)" "task     $second")"
sleep 1.5; check "the runner ends with the queue" "" "$(readlink "$HUB/queue/runner" || true)"
third="$(P task demo --size large --queue three | sed -n '1s/ .*//p')"
check "--queue with room: starts at once, no entry" "yes 1" "$([ -f "$T/$third/pid" ] && echo yes || echo no) $(ls -d "$HUB"/queue/q* | grep -c .)"
at one 0.1 0.1; o="$(P reply "$third" --queue more)"; q="$(printf '%s\n' "$o" | sed -n 's/^queued as \(q[0-9-]*\):.*/\1/p')"
check "a reply waits for the running task; its prompt is untouched" "yes three" "$(says "$o" "$third is still running") $(cat "$T/$third/prompt.txt")"
check "ls: a waiting reply" "in queue one large" "$(P ls | grep -F -- "- $q " | sed -E 's/^  - [^ ]+ +//' | tr -s ' ')"
check "queue rm" "$q taken out|nothing waits" "$(P queue rm "$q")|$(P queue)"
check "queue rm takes only queue ids" "usage" "$(P queue rm ../tasks 2>&1 | grep -o usage || true)"
o="$(P task demo --repo nope --queue x 2>&1)" && rc=0 || rc=$?
check "--queue: a wrong command fails at once" "1 yes 1" "$rc $(says "$o" 'no folder nope') $(ls -d "$HUB"/queue/q* | grep -c .)"
check "--size and --queue do not go with --codex" "yes yes" "$(says "$(P task demo --codex --size small x 2>&1 || true)" 'do not go with --codex') $(says "$(P task demo --size big x 2>&1 || true)" '--size takes')"
o="$(P task demo --size large --over-limit --queue four 2>&1)"; q="$(printf '%s\n' "$o" | sed -n 's/^queued as \(q[0-9-]*\):.*/\1/p')"
check "--over-limit stays with a queued task" 1 "$(grep -c '^--over-limit$' "$HUB/queue/$q/args")"; P queue rm "$q" >/dev/null
kill "$(cat "$T/$third/pid")" 2>/dev/null || true

finish
