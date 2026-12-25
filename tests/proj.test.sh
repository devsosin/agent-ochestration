#!/bin/bash
# Unit checks for bin/proj helpers. Runs under macOS /bin/bash 3.2 on purpose.
set -euo pipefail
AGENT_HUB_HOME="$(mktemp -d)"; export AGENT_HUB_HOME
trap 'rm -rf "$AGENT_HUB_HOME"' EXIT
. "$(dirname "$0")/../bin/proj"

fails=0
check() { # check <description> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi
}

check "compose name lowercases and maps dots" "proj-sosincommerce-be" "$(compose_name SosinCommerce-BE)"
check "compose name keeps underscores"        "proj-my_app-v2" "$(compose_name my_app.v2)"
check "container name"                         "proj-coffee-agent-1" "$(container coffee)"

for n in coffee SosinCommerce-BE a.b_c 9lives; do
  check "valid name $n" yes "$(valid_name "$n" && echo yes || echo no)"
done
for n in "" -lead .hidden "has space" "a/b" '$(x)'; do
  check "invalid name '$n'" no "$(valid_name "$n" && echo yes || echo no)"
done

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
      t="$AGENT_HUB_HOME/tasks/$p/$i"; mkdir -p "$t"; echo "PROJECT=$p" > "$t/meta"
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
check "status: count and prompt's first line" "tasks running 2/$MAX_TASKS (MAX_TASKS)|first line" "$(sed -n 1p "$AGENT_HUB_HOME/status.out")|$(sed -n 's/^1 .* running  //p' "$AGENT_HUB_HOME/status.out")"
check "status calls docker once per project with unfinished tasks" "exec exec " "$(tr '\n' ' ' < "$AGENT_HUB_HOME/docker-status.log")"
check "ls counts running tasks" "running 2" "$(awk '$1 == "many" {print $4, $5}' "$AGENT_HUB_HOME/ls.out")"
check "ls: a stopped container runs nothing" "exited 0" "$(awk '$1 == "off" {print $4, $5}' "$AGENT_HUB_HOME/ls.out")"
check "ls calls docker once, plus once per running project" "ps exec " "$(tr '\n' ' ' < "$AGENT_HUB_HOME/docker.log")"
check "ls without docker shows absent" "absent 0" "$(awk '$1 == "many" {print $4, $5}' "$AGENT_HUB_HOME/ls-down.out")"
rm -rf "$AGENT_HUB_HOME/tasks/many" "$AGENT_HUB_HOME/tasks/off" "$(env_file many)" "$(env_file off)"
check "wait returns at once for a finished task" 0 "$(wait_task "$d" 5 >/dev/null; echo $?)"

# Removed projects' tasks are hidden from the list.
mkdir -p "$AGENT_HUB_HOME/projects"
check "task of unregistered project hidden" 0 "$(status_list '*' | grep -c t1 || true)"
printf 'PROJECT_NAME=demo\n' > "$(env_file demo)"
check "task of registered project listed" 1 "$(status_list '*' | grep -c t1 || true)"
check "status shows running count and MAX_TASKS" "tasks running 0/$MAX_TASKS (MAX_TASKS)" "$(status_list '*' | sed -n 1p)"

# Aliases replace their line in the env file.
cmd_alias demo 스모크 >/dev/null; cmd_alias demo 데모 >/dev/null
check "alias is replaced, not duplicated" "데모" "$(project_var demo ALIAS)"
check "one alias line" 1 "$(grep -c '^ALIAS=' "$(env_file demo)")"

# --purge refuses while work exists only locally.
r="$(mktemp -d)"; git -C "$r" init -q -b main
git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
check "local-only commit is unsaved work" 1 "$(unsaved_work "$r" | grep -c 'on no remote')"
touch "$r/new.txt"
check "uncommitted file is unsaved work" 1 "$(unsaved_work "$r" | grep -c uncommitted)"
rm -rf "$r"

# Workspaces: repos inside are checked one by one; loose top-level files count as unsaved.
w="$(mktemp -d)"; o="$(mktemp -d)"
git init -q --bare "$o/origin.git"
git -C "$w" clone -q "$o/origin.git" api 2>/dev/null
git -C "$w/api" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init && git -C "$w/api" push -q origin HEAD 2>/dev/null
check "is_repo: workspace root is not a repo" no "$(is_repo "$w" && echo yes || echo no)"
check "is_repo: repo inside workspace" yes "$(is_repo "$w/api" && echo yes || echo no)"
check "is_repo: folder inside a repo is not a repo" no "$(mkdir -p "$w/api/src"; is_repo "$w/api/src" && echo yes || echo no)"
check "is_repo: missing folder is not a repo" no "$(is_repo "$w/gone" && echo yes || echo no)"
check "ws_repos lists repo folders" api "$(ws_repos "$w")"
check "clean pushed workspace has nothing unsaved" "" "$(unsaved_work "$w")"
echo notes > "$w/NOTES.md"
check "loose file in workspace is unsaved" 1 "$(unsaved_work "$w" | grep -c 'not in any repo')"
check "uses_rust finds a nested Cargo.toml" yes "$(touch "$w/api/Cargo.toml"; uses_rust "$w" && echo yes || echo no)"
check "uses_rust is false without Cargo.toml" no "$(uses_rust "$o" && echo yes || echo no)"
rm -rf "$w" "$o"

# rm refuses piped consent.
check "rm refuses piped y" "confirmation needed" "$(echo y | (cmd_rm demo 2>&1) | grep -o 'confirmation needed' || true)"

# Task ids: yymmdd-HHMMSS-NNNN, reserved by their dir, unique even for many tasks in the same second.
i1="$(new_task_id demo)"
check "task id format" yes "$(echo "$i1" | grep -qE '^[0-9]{6}-[0-9]{6}-[0-9]{4}$' && echo yes || echo no)"
check "task id dir is reserved" yes "$([ -d "$AGENT_HUB_HOME/tasks/demo/$i1" ] && echo yes || echo no)"
ids="$(for _ in 1 2 3 4 5 6 7 8; do new_task_id demo & done; wait)"
check "parallel task ids are unique" 8 "$(echo "$ids" | sort -u | grep -c .)"
for i in $i1 $ids; do rmdir "$AGENT_HUB_HOME/tasks/demo/$i"; done

# Usage comes from the newest rate_limit_event of the account's tasks; past windows count as 0.
u="$AGENT_HUB_HOME/tasks/demo/u1"; mkdir -p "$u"; printf 'PROJECT=demo\nACCOUNT=acct\n' > "$u/meta"
future=$(( $(date +%s) + 3600 )); past=$(( $(date +%s) - 60 ))
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.97,"resetsAt":%s,"status":"allowed"},"seven_day":{"utilization":0.4,"resetsAt":%s,"status":"allowed"}}}}\n' "$future" "$past" > "$u/log.jsonl"
check "5h usage shown as percent" yes "$(usage_line acct | grep -q '5h 97%' && echo yes || echo no)"
check "expired 7d window counts as 0" yes "$(usage_line acct | grep -q '7d 0%' && echo yes || echo no)"
check "over USAGE_MAX blocks" blocked "$( (USAGE_MAX=0.95; usage_ok acct) >/dev/null 2>&1 && echo ok || echo blocked)"
check "under a higher USAGE_MAX passes" ok "$( (USAGE_MAX=0.99; usage_ok acct) >/dev/null 2>&1 && echo ok || echo blocked)"
w="$AGENT_HUB_HOME/tasks/demo/w1"; mkdir -p "$w"; printf 'PROJECT=demo\nACCOUNT=warn\n' > "$w/meta"
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"seven_day":{"utilization":0.79,"resetsAt":%s,"status":"allowed_warning"}}}}\n' "$future" > "$w/log.jsonl"
check "allowed_warning under USAGE_MAX passes" ok "$( (USAGE_MAX=0.95; usage_ok warn) >/dev/null 2>&1 && echo ok || echo blocked)"
sed -i '' 's/allowed_warning/rejected/' "$w/log.jsonl"
check "rejected blocks under USAGE_MAX" blocked "$( (USAGE_MAX=0.95; usage_ok warn) >/dev/null 2>&1 && echo ok || echo blocked)"
check "account without tasks has no data" "usage: no data yet" "$(usage_line nobody)"
mkdir -p "$AGENT_HUB_HOME/usage"; sleep 1
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.02,"resetsAt":%s,"status":"allowed"}}}}\n' "$future" > "$AGENT_HUB_HOME/usage/acct.jsonl"
check "newer probe result wins over task log" yes "$(usage_line acct | grep -q '5h 2%' && echo yes || echo no)"

# A task counts for the account of its last run; an empty newer log does not hide older data.
sleep 1; m="$AGENT_HUB_HOME/tasks/demo/m1"; mkdir -p "$m"; printf 'PROJECT=demo\nACCOUNT=acct\nACCOUNT=moved\n' > "$m/meta"
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.55,"resetsAt":%s,"status":"allowed"}}}}\n' "$future" > "$m/log.jsonl"
check "task counts for its last run's account" yes "$(usage_line moved | grep -q '5h 55%' && echo yes || echo no)"
check "and not for the earlier one" yes "$(usage_line acct | grep -q '5h 2%' && echo yes || echo no)"
e="$AGENT_HUB_HOME/tasks/demo/e1"; mkdir -p "$e"; printf 'PROJECT=demo\nACCOUNT=moved\n' > "$e/meta"; : > "$e/log.jsonl"
check "empty newer log is skipped" yes "$(usage_line moved | grep -q '5h 55%' && echo yes || echo no)"
rm -rf "$m" "$e"

# A Codex task's log has no Claude limits and must not hide the account's last Claude data.
sleep 1; c="$AGENT_HUB_HOME/tasks/demo/c1"; mkdir -p "$c"; printf 'PROJECT=demo\nACCOUNT=acct\nAGENT=codex\n' > "$c/meta"
echo '{"type":"thread.started","thread_id":"th"}' > "$c/log.jsonl"
check "codex task log is not a Claude usage source" yes "$(usage_line acct | grep -q '5h 2%' && echo yes || echo no)"
rm -rf "$c"

# Helper accounts (Codex logins), listed apart and linked from Claude accounts.
mkdir -p "$AGENT_HUB_HOME/accounts/acct" "$AGENT_HUB_HOME/accounts/two" "$AGENT_HUB_HOME/helpers/codex/main"
check "no helper account: label -" - "$(helper_label acct codex)"
helper_set_link acct codex main; helper_set_link two codex main
check "link read back" main "$(helper_link acct codex)"
check "linked without login" "main(no login)" "$(helper_label acct codex)"
echo '{}' > "$AGENT_HUB_HOME/helpers/codex/main/auth.json"
check "linked and logged in" main "$(helper_label acct codex)"
check "one Codex account shared by two Claude accounts" "acct two" "$(helper_users codex main)"
helper_set_link two codex ""
check "unlink removes the line" "" "$(helper_link two codex)"
check "unlink keeps other tools" 0 "$(grep -c . "$AGENT_HUB_HOME/accounts/two/helpers" || true)"
printf 'PROJECT_NAME=hp\nACCOUNT=acct\n' > "$(env_file hp)"; printf 'PROJECT_NAME=hq\nACCOUNT=two\n' > "$(env_file hq)"
check "project mounts its account's Codex account" "$AGENT_HUB_HOME/helpers/codex/main" "$(helper_mount hp codex)"
check "project without one gets its own empty folder" "$AGENT_HUB_HOME/helpers/none/hq/codex" "$(helper_mount hq codex)"
check "helper_need refuses an account without one" "has no codex account" "$( (helper_need hq codex) 2>&1 | grep -o 'has no codex account')"
check "helper rm refuses while in use" "is used by: acct" "$( (helper_rm codex main) 2>&1 | grep -o 'is used by: acct')"
rm -f "$(env_file hp)" "$(env_file hq)"

# Logins kept in accounts/<alias>/codex before helper accounts move to helpers/codex/<alias>.
mkdir -p "$AGENT_HUB_HOME/accounts/old/codex" "$AGENT_HUB_HOME/accounts/empty/codex"
echo '{}' > "$AGENT_HUB_HOME/accounts/old/codex/auth.json"
helpers_migrate 2>/dev/null
check "migrate: login moved" yes "$(helper_state codex old)"
check "migrate: account linked" old "$(helper_link old codex)"
check "migrate: empty folder dropped, not linked" "no -" "$([ -e "$AGENT_HUB_HOME/accounts/empty/codex" ] && echo yes || echo no) $(helper_label empty codex)"
check "migrate: runs once" "" "$(helpers_migrate 2>&1)"

# Plan limits per helper account (agent-usage output kept by helper_usage_refresh).
mkdir -p "$AGENT_HUB_HOME/usage/helpers"
printf '%s\n' "{\"tool\":\"codex\",\"checked_at\":$future,\"plan\":\"plus\",\"windows\":[{\"name\":\"5h\",\"used\":0.29,\"resets_at\":$future},{\"name\":\"7d\",\"used\":0.4,\"resets_at\":1}],\"error\":null}" > "$(helper_usage_file codex main)"
printf '%s\n' "{\"tool\":\"codex\",\"checked_at\":$future,\"plan\":null,\"windows\":[],\"error\":\"rateLimits: HTTP 401\"}" > "$(helper_usage_file codex old)"
check "codex line shows plan and percent" yes "$(helper_usage_line codex main | grep -q '^(plus)  5h 29% (until' && echo yes || echo no)"
check "expired helper window is dropped" no "$(helper_usage_line codex main | grep -q '7d' && echo yes || echo no)"
check "check error is shown" yes "$(helper_usage_line codex old | grep -q '^error: rateLimits: HTTP 401' && echo yes || echo no)"
mkdir -p "$AGENT_HUB_HOME/helpers/codex/fresh"; echo '{}' > "$AGENT_HUB_HOME/helpers/codex/fresh/auth.json"
check "logged in, never checked: says so" "not checked yet (proj usage --refresh)" "$(helper_usage_line codex fresh)"
check "no login, no data: nothing" "" "$(helper_usage_line codex nobody)"
check "codex under USAGE_MAX passes" ok "$( (USAGE_MAX=0.95; helper_usage_ok codex main) >/dev/null 2>&1 && echo ok || echo blocked)"
check "codex over USAGE_MAX blocks" blocked "$( (USAGE_MAX=0.2; helper_usage_ok codex main) >/dev/null 2>&1 && echo ok || echo blocked)"
# A failed check (old image without agent-usage, docker error) becomes an error line instead of nothing.
( docker() { case "$1" in image) return 0 ;; run) echo 'exec: "agent-usage": executable file not found in $PATH' >&2; return 127 ;; esac; }
  helper_usage_refresh codex fresh )
check "failed check is shown as an error" yes "$(helper_usage_line codex fresh | grep -q 'error: agent-usage failed: exec: "agent-usage": executable file not found' && echo yes || echo no)"
( docker() { case "$1" in image) return 0 ;; run) echo '{"tool":"codex","checked_at":1,"plan":"free","windows":[],"error":null}'; echo noise ;; esac; }
  helper_usage_refresh codex fresh )
check "check output kept, noise dropped" free "$(jq -r .plan "$(helper_usage_file codex fresh)")"
check "proj usage lists helper accounts apart" 1 "$(cmd_usage | sed -n '/^codex$/,$p' | grep -c '^  fresh  *(free)')"
# --refresh runs every check at once: three 1-second checks take about 1 second, not 3.
( usage_probe() { sleep 1; }; helper_usage_refresh() { sleep 1; }
  s0=$(date +%s); cmd_usage --refresh >/dev/null; echo $(( $(date +%s) - s0 )) > "$AGENT_HUB_HOME/elapsed" )
check "usage --refresh runs the checks in parallel" yes "$([ "$(cat "$AGENT_HUB_HOME/elapsed")" -le 2 ] && echo yes || echo no)"
check "proj usage shows the Claude account's helpers" 1 "$(cmd_usage | grep -c '^  acct .*\[codex=main\]')"

check "tilde shortens home paths" "~/Storage/agents/x" "$(tilde "$HOME/Storage/agents/x")"
check "tilde keeps other paths" "/Volumes/other/x" "$(tilde /Volumes/other/x)"

# Hub settings follow WORKSPACE_ROOT / AGENT_HUB_HOME.
s="$(WORKSPACE_ROOT="$HOME/Storage" hub_settings)"
check "hub settings: workspace read rule" yes "$(jq -e '.permissions.allow | index("Read(~/Storage/**)")' "$s" >/dev/null && echo yes || echo no)"
check "hub settings: accounts deny follows hub home" "Read(/$AGENT_HUB_HOME/accounts/**)" "$(jq -r '.permissions.deny[0]' "$s")"
check "hub settings: plain additionalDirectories" "$HOME/Storage" "$(jq -r '.permissions.additionalDirectories[0]' "$s")"

check "hub settings: may edit only its own project notes" "Edit(/$AGENT_HUB_HOME/hub/projects/**)" "$(jq -r '.permissions.allow[] | select(test("^(Edit|Write)"))' "$s")"
check "hub settings: hooks point at this repo and hub home" 4 "$(jq -r '.hooks[][].hooks[].command' "$s" | grep -cE "^'$REPO_DIR/hub/hooks/hub-notes' (forget|prompt|pre|post) '$AGENT_HUB_HOME'\$")"

check "hub may manage plugin sources" yes "$(jq -e '.permissions.allow | index("Bash(proj plugin source*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may list and update reference repos" yes "$(jq -e '.permissions.allow | index("Bash(proj ref ls*)") and index("Bash(proj ref update*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may not mount reference repos unasked" no "$(jq -e '.permissions.allow | index("Bash(proj ref add*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may check and update knowledge" yes "$(jq -e '.permissions.allow | index("Bash(proj knowledge status*)") and index("Bash(proj knowledge update*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub has no allow rule for per-project plugin add/rm" 0 "$(jq '[.permissions.allow[] | select(test("proj plugin \\*|proj plugin [^sl]"))] | length' "$s")"

# Plugins: marketplace clones on the host, per-project managed settings.
src="$(mktemp -d)"; mkdir -p "$src/.claude-plugin"
printf '{"name":"pony-mkt","plugins":[{"name":"ponytail","source":"./"}]}\n' > "$src/.claude-plugin/marketplace.json"
git -C "$src" init -q -b main && git -C "$src" add -A && git -C "$src" -c user.name=t -c user.email=t@t commit -q -m init
plugin_source add "file://$src" >/dev/null
check "source add names the folder after marketplace.json" yes "$([ -f "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json" ] && echo yes || echo no)"
check "source add leaves no temp folder" "" "$(ls -A "$PLUGINS_DIR" | grep '^\.add' || true)"
check "source add refuses an existing marketplace" "already exists" "$( (plugin_source add "file://$src") 2>&1 | grep -o 'already exists' || true)"
check "source ls lists plugins" 1 "$(plugin_source ls | grep -c 'pony-mkt.*plugins: ponytail')"
rm -rf "$src"
mkdir -p "$AGENT_HUB_HOME/harness/.claude-plugin"
printf '{"name":"devsosin-harness","plugins":[{"name":"harness"}]}\n' > "$AGENT_HUB_HOME/harness/.claude-plugin/marketplace.json"
printf 'PROJECT_NAME=p1\nHARNESS_DIR=%s\n' "$AGENT_HUB_HOME/harness" > "$(env_file p1)"
printf 'PROJECT_NAME=p2\nHARNESS_DIR=%s\n' "$AGENT_HUB_HOME/harness" > "$(env_file p2)"
sf="$(settings_file p1)"
ensure_settings p1
check "default settings: harness on" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$sf")"
check "default settings: harness not a cached managed plugin" "null null" "$(jq -r '"\(.enabledPlugins["harness@devsosin-harness"]) \(.extraKnownMarketplaces["devsosin-harness"])"' "$sf")"
ino="$(stat -f %i "$sf")"
plugin_add p1 ponytail@pony-mkt --env PONYTAIL_DEFAULT_MODE=full --env X=a=b >/dev/null
check "add lists a local-source plugin for --plugin-dir" ponytail@pony-mkt "$(jq -r '.env.AGENT_HUB_PLUGINS' "$sf")"
check "add: local-source plugin not a cached managed plugin" "null null" "$(jq -r '"\(.enabledPlugins["ponytail@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"])"' "$sf")"
check "add sets env options" full "$(jq -r '.env.PONYTAIL_DEFAULT_MODE' "$sf")"
check "env value keeps '='" a=b "$(jq -r '.env.X' "$sf")"
check "settings rewritten in place (bind mount keeps the inode)" "$ino" "$(stat -f %i "$sf")"
check "other project unaffected" null "$(ensure_settings p2; jq '.env.AGENT_HUB_PLUGINS' "$(settings_file p2)")"
check "ls does not show the list as env" 0 "$(plugin_ls p1 | grep -c AGENT_HUB_PLUGINS || true)"
# Remote sources and strict:false entries without a plugin.json stay managed plugins (Claude's cache).
jq '.plugins += [{name: "remote", source: {source: "git-subdir", url: "https://example.com/r.git", path: "p"}},
  {name: "loose", source: "./loose", strict: false}]' "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json" > "$AGENT_HUB_HOME/m.json"
mv "$AGENT_HUB_HOME/m.json" "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json"; mkdir -p "$PLUGINS_DIR/pony-mkt/loose"
plugin_add p1 remote@pony-mkt >/dev/null; plugin_add p1 loose@pony-mkt >/dev/null
check "add: remote source is a managed plugin" "true true /opt/plugins/pony-mkt ponytail@pony-mkt" \
  "$(jq -r '"\(.enabledPlugins["remote@pony-mkt"]) \(.enabledPlugins["loose@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"].source.path) \(.env.AGENT_HUB_PLUGINS)"' "$sf")"
check "ls shows both kinds" 1 "$(plugin_ls p1 | grep -c "harness@devsosin-harness, ponytail@pony-mkt, remote@pony-mkt, loose@pony-mkt ")"
plugin_rm p1 remote@pony-mkt >/dev/null
check "rm of one managed plugin keeps the marketplace for the other" /opt/plugins/pony-mkt "$(jq -r '.extraKnownMarketplaces["pony-mkt"].source.path' "$sf")"
plugin_rm p1 loose@pony-mkt >/dev/null
check "rm of the last managed plugin drops the marketplace" "null ponytail@pony-mkt" "$(jq -r '"\(.extraKnownMarketplaces["pony-mkt"]) \(.env.AGENT_HUB_PLUGINS)"' "$sf")"
check "ls shows plugins and env" 1 "$(plugin_ls p1 | grep -c 'ponytail@pony-mkt.*PONYTAIL_DEFAULT_MODE=full')"
plugin_add p1 ponytail@pony-mkt --env X= >/dev/null
check "KEY= removes an env option" null "$(jq '.env.X' "$sf")"
check "unknown plugin refused" "no plugin" "$( (plugin_add p1 nope@pony-mkt) 2>&1 | grep -o 'no plugin' || true)"
check "unknown marketplace refused" "no plugin" "$( (plugin_add p1 x@missing) 2>&1 | grep -o 'no plugin' || true)"
check "bad --env refused" "KEY=VALUE" "$( (plugin_add p1 ponytail@pony-mkt --env 1X=y) 2>&1 | grep -o 'KEY=VALUE' || true)"
plugin_rm p1 ponytail@pony-mkt >/dev/null
check "rm takes it off the list" "null null" "$(jq -r '"\(.env.AGENT_HUB_PLUGINS) \(.enabledPlugins["ponytail@pony-mkt"])"' "$sf")"
check "rm of a listed plugin that is off refused" "is not on" "$( (plugin_rm p1 ponytail@pony-mkt) 2>&1 | grep -o 'is not on' || true)"
plugin_rm p1 harness@devsosin-harness >/dev/null
check "harness can be turned off" 0 "$(jq -r '.env.AGENT_HUB_HARNESS' "$sf")"
check "rm of a plugin that is off refused" "is not on" "$( (plugin_rm p1 harness@devsosin-harness) 2>&1 | grep -o 'is not on' || true)"
check "ls without harness when off" 0 "$(plugin_ls p1 | grep -c harness || true)"
plugin_add p1 harness@devsosin-harness >/dev/null
check "harness back on" "1 null" "$(jq -r '"\(.env.AGENT_HUB_HARNESS) \(.enabledPlugins["harness@devsosin-harness"])"' "$sf")"
# Settings from before: harness as a managed plugin (on), or removed with its marketplace left (off).
printf '{"extraKnownMarketplaces":{"devsosin-harness":{"source":{"source":"directory","path":"/opt/harness"}}},"enabledPlugins":{"harness@devsosin-harness":true,"x@y":true},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: harness on moves to the switch" "1 null null true" "$(jq -r '"\(.env.AGENT_HUB_HARNESS) \(.enabledPlugins["harness@devsosin-harness"]) \(.extraKnownMarketplaces["devsosin-harness"]) \(.enabledPlugins["x@y"])"' "$(settings_file p2)")"
printf '{"extraKnownMarketplaces":{"devsosin-harness":{"source":{"source":"directory","path":"/opt/harness"}}},"enabledPlugins":{},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: harness off stays off" 0 "$(jq -r '.env.AGENT_HUB_HARNESS' "$(settings_file p2)")"
# Settings from before: local-source plugins as managed plugins move to the list; remote ones stay.
printf '{"extraKnownMarketplaces":{"pony-mkt":{"source":{"source":"directory","path":"/opt/plugins/pony-mkt"}}},"enabledPlugins":{"ponytail@pony-mkt":true,"remote@pony-mkt":true},"env":{"PONYTAIL_DEFAULT_MODE":"full"}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: local plugin moves to the list, remote stays" "ponytail@pony-mkt null true /opt/plugins/pony-mkt full" \
  "$(jq -r '"\(.env.AGENT_HUB_PLUGINS) \(.enabledPlugins["ponytail@pony-mkt"]) \(.enabledPlugins["remote@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"].source.path) \(.env.PONYTAIL_DEFAULT_MODE)"' "$(settings_file p2)")"
printf '{"extraKnownMarketplaces":{"pony-mkt":{"source":{"source":"directory","path":"/opt/plugins/pony-mkt"}}},"enabledPlugins":{"ponytail@pony-mkt":true},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: marketplace dropped when no managed plugin is left" "ponytail@pony-mkt {}" \
  "$(jq -c -r '"\(.env.AGENT_HUB_PLUGINS) \(.extraKnownMarketplaces)"' "$(settings_file p2)")"

# agent-run's --plugin-dir folders (image/plugin-dirs) for container paths under a fake /opt.
opt="$(mktemp -d)"; mkdir -p "$opt/harness/plugins" "$opt/plugins/rooted/.claude-plugin" "$opt/plugins/rooted/plugins/x"
ln -s "$PLUGINS_DIR/pony-mkt" "$opt/plugins/pony-mkt"
echo '{"name":"rooted","metadata":{"pluginRoot":"./plugins"},"plugins":[{"name":"x","source":"x"}]}' > "$opt/plugins/rooted/.claude-plugin/marketplace.json"
echo '{"env":{"AGENT_HUB_PLUGINS":"ponytail@pony-mkt x@rooted remote@pony-mkt gone@nowhere"}}' > "$opt/s.json"
pd() { AGENT_HUB_SETTINGS="$opt/s.json" AGENT_HUB_OPT="$opt" "$REPO_DIR/image/plugin-dirs" "$@"; }
check "plugin-dirs: harness, then each listed local plugin folder" "$opt/harness/plugins $opt/plugins/pony-mkt $opt/plugins/rooted/plugins/x" "$(pd 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
check "plugin-dirs: warns about plugins it cannot load" 2 "$(pd 2>&1 >/dev/null | grep -c 'skipped')"
echo '{"env":{"AGENT_HUB_HARNESS":"0"}}' > "$opt/s.json"
check "plugin-dirs: harness off, nothing listed" "" "$(pd)"
check "plugin-dirs: one plugin's folder" "$opt/plugins/rooted/plugins/x" "$(pd "$opt/plugins/rooted" x)"
check "plugin-dirs: strict:false needs a plugin.json" 1 "$(pd "$opt/plugins/pony-mkt" loose >/dev/null; echo $?)"
mkdir -p "$opt/plugins/pony-mkt/loose/.claude-plugin"; echo '{"name":"loose"}' > "$opt/plugins/pony-mkt/loose/.claude-plugin/plugin.json"
check "plugin-dirs: strict:false with a plugin.json loads" "$opt/plugins/pony-mkt/loose" "$(pd "$opt/plugins/pony-mkt" loose)"
rm -rf "$opt"
rm -f "$(env_file p1)" "$(env_file p2)" "$sf" "$(settings_file p2)"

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
echo x > "$r/f.txt"
check "dirty checkout is refused" "uncommitted changes" "$( (task_workdir "$r" c2 0) 2>&1 | grep -o 'uncommitted changes' || true)"
check "refused task leaves the branch alone" "agent/c1" "$(git -C "$r" rev-parse --abbrev-ref HEAD)"
check "dirty checkout still allows --worktree" "$r/.worktrees/c3" "$(task_workdir "$r" c3 1 && echo "$WORKDIR")"
check "worktree task: own branch in the worktree" "agent/c3" "$(git -C "$r/.worktrees/c3" rev-parse --abbrev-ref HEAD)"
check ".worktrees is not a change in the checkout" "?? f.txt" "$(git -C "$r" status --porcelain)"
rm "$r/f.txt"
td="$AGENT_HUB_HOME/tasks/demo/c1"; mkdir -p "$td"; printf 'PROJECT=demo\nWORKDIR=%s\n' "$r" > "$td/meta"
check "second task in the same checkout is refused" "already working" "$( (running_tasks() { echo "$td"; }; task_workdir "$r" c4 0) 2>&1 | grep -o 'already working' || true)"
check "task in a subfolder of a running task's folder is refused" "already working" "$( (running_tasks() { echo "$td"; }; mkdir -p "$r/sub"; task_workdir "$r/sub" c5 0) 2>&1 | grep -o 'already working' || true)"
rmdir "$r/sub"
printf 'PROJECT=demo\nWORKDIR=%s\n' "$r/.worktrees/c3" > "$td/meta"
check "running --worktree task does not block the checkout" "agent/c6" "$( (running_tasks() { echo "$td"; }; task_workdir "$r" c6 0 && git -C "$r" rev-parse --abbrev-ref HEAD) 2>&1)"
git -C "$r" switch -q agent/c1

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
check "close refuses a folder holding another worktree" yes "$(d="$HUB/tasks/cl/outer"; mkdir -p "$d"; printf 'PROJECT=cl\nBRANCH=outer\nWORKDIR=%s\n' "$r/.worktrees/outer" > "$d/meta"; echo 0 > "$d/exit"; o="$( (cmd_close outer) 2>&1 || true)"; case "$o" in *"another worktree is inside"*) echo yes ;; *) echo no ;; esac)"
d="$HUB/tasks/cl/merged"; echo PROJECT=cl >> "$d/meta"; echo 0 > "$d/exit"; echo '{"type":"system","subtype":"init","session_id":"s-9"}' > "$d/log.jsonl"; mkdir -p "$HUB/sessions/cl"; : > "$HUB/sessions/cl/s-9.jsonl"
( launch() { :; }; cmd_reply merged more )
check "reply brings a removed worktree back" feat/merged "$(git -C "$r/.worktrees/merged" rev-parse --abbrev-ref HEAD)"
rm -rf "$c" "$(env_file cl)" "$HUB/tasks/cl" "$HUB/sessions/cl"

# Issues named in a task's prompts (image/hooks/pr-check acts on them).
td="$(mktemp -d)"
printf '## 2026-12-23\nFix #12 and (acme/api#7), see https://github.com/acme/web/issues/9#issuecomment-1. #12 again, color #fff, a&#39;b, x#3\n' > "$td/prompts.log"
check "task issues: forms, once each" "#12 acme/api#7 acme/web#9" "$(task_issues "$td")"
echo 'rename the helper' > "$td/prompts.log"; check "task issues: none" "" "$(task_issues "$td")"
echo 'Review client PR #231, #232와 #90 for issue #12' > "$td/prompts.log"; check "task issues: pull requests left out" "#12" "$(task_issues "$td")"
echo MERGE=1 > "$td/meta"; echo 'Merge #5 and acme/web PR #6. 이슈 #13, Refs acme/api#7' > "$td/prompts.log"
check "task issues: merge task, bare numbers are pull requests" "#13 acme/api#7" "$(task_issues "$td")"

# The report a Stop hook interrupted stays in the result.
ev() { jq -nc --arg t "$1" --arg i "$2" --arg x "$3" '{type: $t, message: {id: $i, content: [{type: "text", text: $x}]}, parent_tool_use_id: null}'; }
{ echo '{"type":"system","subtype":"init"}'; ev assistant m0 "old report"; ev user u "Stop hook feedback:
x"; echo '{"type":"result","result":"old"}'
  echo '{"type":"system","subtype":"init"}'; ev assistant m1 "full"; ev assistant m1 "report"; ev user u "Stop hook feedback:
add a row"; ev assistant m2 "row added"; echo '{"type":"result","result":"row added"}'; } > "$td/log.jsonl"
check "task result: report before the hook, last run only" "full||report||--- after a stop hook:||row added|" "$(task_result "$td" | tr '\n' '|')"
{ echo '{"type":"system","subtype":"init"}'; ev assistant m1 "done"; echo '{"type":"result","result":"done"}'; } > "$td/log.jsonl"
check "task result: no hook, unchanged" "done" "$(task_result "$td")"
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
mkdir -p "$AGENT_HUB_HOME/accounts/tracc"; echo "ACCOUNT=tracc" > "$(env_file demo)"
printf 'GIT_AUTHOR_NAME=someone-long-name\nFAKE_SECRET="odd-value-0123456789"\n' > "$AGENT_HUB_HOME/accounts/tracc/git.env"
printf 'tok-a-0123456789' > "$AGENT_HUB_HOME/accounts/tracc/claude.token"; printf 'tok-b-0123456789' > "$AGENT_HUB_HOME/accounts/tracc/gh.token"   # no newline
echo '{"env":{"PLUG_API_KEY":"plug-value-0123456789","MODE":"not-a-secret-value"}}' > "$sf0"
pad="$(printf 'p%.0s' $(seq 1 150))"
jq -nc --arg a "Exit code 1 tok-a-0123456789 tok-b-0123456789 odd-value-0123456789 plug-value-0123456789 someone-long-name not-a-secret-value" --arg b "$pad odd-value-0123456789" \
  '{type:"user",sessionId:"S1",timestamp:"2026-11-19T03:00:00.000Z"} + ({uuid:"x1",message:{content:[{type:"tool_result",tool_use_id:"t",content:$a}]}}, {uuid:"x2",message:{content:[{type:"tool_result",tool_use_id:"t",content:$b}]}})' > "$sd/S1b.jsonl"
t2="$(TZ=Asia/Seoul transcript_md "$td")"
check "transcript: exact secret values redacted, others kept" 1 "$(printf '%s\n' "$t2" | grep -cxF '← Exit code 1 [REDACTED] [REDACTED] [REDACTED] [REDACTED] someone-long-name not-a-secret-value')"
check "transcript: no part of a cut secret" 0 "$(printf '%s\n' "$t2" | grep -c 'p odd-')"
rm -rf "$sd/S1b.jsonl" "$AGENT_HUB_HOME/accounts/tracc" "$sf0"
for f in "$(env_file demo)" "$sf0"; do [ ! -f "$f.bak" ] || mv "$f.bak" "$f"; done
check "transcript: no thinking, api requests, or other sessions" 0 "$(printf '%s\n' "$t" | grep -cE 'hidden thoughts|SECRET-REQUEST|another task')"
check "transcript: proj transcript writes the file" yes "$(cmd_transcript tr1 >/dev/null && [ -s "$td/transcript.md" ] && echo yes || echo no)"
echo 0 > "$td/exit"; touch -t 202001010000 "$td/transcript.md"
transcript_fresh "$td"
check "transcript: regenerated when the task finished after it" yes "$([ "$td/exit" -nt "$td/transcript.md" ] && echo no || echo yes)"
check "transcript: missing sessions is an error" "no session records" "$( (rm -rf "$AGENT_HUB_HOME/sessions"; cmd_transcript tr1) 2>&1 | grep -o 'no session records' || true)"
rm -f "$td/transcript.md"; transcript_fresh "$td"
check "transcript: stub when there is nothing to read" 1 "$(grep -c 'No session records found' "$td/transcript.md")"
rm -rf "$td"

# proj hub use: only to an account whose host Claude config is logged in; writes HUB_ACCOUNT.
hh="$(mktemp -d)"; mkdir -p "$hh/.claude-ready"; echo '{"oauthAccount":{}}' > "$hh/.claude-ready/.claude.json"
check "hub use refuses an account that is not logged in" "not set up" "$( (HOME="$hh"; launchctl() { return 1; }; cmd_hub use nope) 2>&1 | grep -o 'not set up' || true)"
( HOME="$hh"; launchctl() { return 1; }; cmd_hub use ready ) >/dev/null
check "hub use writes HUB_ACCOUNT" "HUB_ACCOUNT=ready" "$(grep '^HUB_ACCOUNT=' "$AGENT_HUB_HOME/config")"
( HOME="$hh"; launchctl() { return 1; }; cmd_hub use ready ) >/dev/null
check "hub use keeps one HUB_ACCOUNT line" 1 "$(grep -c '^HUB_ACCOUNT=' "$AGENT_HUB_HOME/config")"
rm -rf "$hh"

# Settings profiles: common + team rules go into the project's managed settings; plugins and env stay.
printf 'PROJECT_NAME=prof\nPROJECT_DIR=/w/prof\n' > "$(env_file prof)"
ensure_settings prof
s="$(settings_file prof)"
check "profile: dev by default" dev "$(project_profile prof)"
check "profile: common env deny" yes "$(jq -e '.permissions.deny | index("Read(//**/.env)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: guard hook" yes "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$s" | grep -q hooks/guard && echo yes || echo no)"
check "profile: work log hook" yes "$(jq -r '.hooks.Stop[0].hooks[0].command' "$s" | grep -q hooks/worklog && echo yes || echo no)"
check "profile: dev does not deny push" no "$(jq -e '.permissions.deny | index("Bash(git push*)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: dev has the Rust stop check" yes "$(jq -r '.hooks.Stop[].hooks[].command' "$s" | grep -q 'rust-check stop' && echo yes || echo no)"
check "profile: dev has the Rust edit check" yes "$(jq -r '.hooks.PostToolUse[].hooks[].command' "$s" | grep -q 'rust-check edit' && echo yes || echo no)"
check "profile: harness switch kept" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$s")"
write_settings prof '.env.FOO = "1"'
cmd_profile prof marketing >/dev/null
check "profile: switched" marketing "$(project_var prof PROFILE)"
check "profile: marketing denies push" yes "$(jq -e '.permissions.deny | index("Bash(git push*)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: marketing has no Rust checks" no "$(jq -r '[.hooks[][].hooks[].command] | join(" ")' "$s" | grep -q rust-check && echo yes || echo no)"
check "profile: common deny kept" yes "$(jq -e '.permissions.deny | index("Read(//**/.env)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: env kept on switch" 1 "$(jq -r .env.FOO "$s")"
check "profile: hooks not doubled" 1 "$(jq '.hooks.PreToolUse | length' "$s")"
check "profile: unknown profile refused" "unknown profile" "$( (cmd_profile prof sales) 2>&1 | grep -o 'unknown profile' || true)"
check "profile: show" "prof: marketing" "$(cmd_profile prof)"
check "profile: name in env for the work log" marketing "$(jq -r .env.AGENT_HUB_PROFILE "$s")"
check "profile: project dir in env for the guard" /w/prof "$(jq -r .env.AGENT_HUB_PROJECT_DIR "$s")"
check "profile: not listed as a plugin option" "prof: harness@devsosin-harness  env: FOO=1" "$(plugin_ls prof)"

# Reference repos (proj ref): host clones mounted read-only, only in the projects that list them.
check "ref name from owner/repo" api "$(ref_name devsosin/api)"
check "ref name from https URL" api "$(ref_name https://github.com/devsosin/api.git)"
check "ref name from ssh URL" api "$(ref_name git@github.com:devsosin/api.git)"
check "ref name refs is refused" no "$(ref_name devsosin/refs >/dev/null && echo yes || echo no)"
REFS_DIR="$(mktemp -d)/refs"; o="$(mktemp -d)"
git init -q --bare -b main "$o/api.git"; git clone -q "$o/api.git" "$o/w" 2>/dev/null
git -C "$o/w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one; git -C "$o/w" push -q origin HEAD:main
printf 'PROJECT_NAME=refp\nPROJECT_DIR=/w/refp\n' > "$(env_file refp)"
printf 'PROJECT_NAME=refq\nPROJECT_DIR=/w/refq\n' > "$(env_file refq)"
eval "$(declare -f dc | sed '1s/^dc /dc_real /')"   # kept for the knowledge checks below
dc() { refs_override "$1" >/dev/null; }   # no Docker here: only the override file
check "no refs: no override file" "" "$(refs_override refp)"
cmd_ref add refp "file://$o/api.git" >/dev/null 2>&1
check "ref add clones into REFS_DIR" yes "$([ -d "$REFS_DIR/api/.git" ] && echo yes || echo no)"
check "ref add lists it" api "$(project_var refp REFS)"
f="$(refs_override refp)"
check "override mounts read-only at /refs" 1 "$(grep -c "source: \"$REFS_DIR/api\", target: /refs/api, read_only: true" "$f")"
check "other project gets no mount" "" "$(refs_override refq)"
cmd_ref add refp "file://$o/api.git" >/dev/null 2>&1
check "ref add twice keeps one entry" api "$(project_var refp REFS)"
cmd_ref add refq "file://$o/api.git" >/dev/null 2>&1
check "second project reuses the clone" "refp refq" "$(ref_ls | awk '$1 == "api" {print $4, $5}')"
check "same name from another owner refused" "is a clone of" "$( (cmd_ref add refq other/api) 2>&1 | grep -o 'is a clone of' || true)"
check "bare name refused for add" "owner/repo or a URL" "$( (cmd_ref add refq api) 2>&1 | grep -o 'owner/repo or a URL' || true)"
git -C "$o/w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two; git -C "$o/w" push -q origin HEAD:main
refresh_refs refp
check "refresh pulls the new commit" "$(git -C "$o/w" rev-parse HEAD)" "$(git -C "$REFS_DIR/api" rev-parse HEAD)"
git -C "$REFS_DIR/api" remote set-url origin "file://$o/gone.git"; rm -f "$REFS_DIR/api/.git/agent-hub-pulled"   # not within the 5 min skip
check "failed pull warns and does not stop" "0 could not update" "$(refresh_refs refp 2>&1 >/dev/null | grep -o 'could not update' | sed 's/^/0 /')"
check "ref update reports failure" 1 "$(ref_update >/dev/null 2>&1; echo $?)"
check "ref add refused while a task runs" "running tasks" "$( (running_tasks() { echo t; }; cmd_ref add refp "file://$o/api.git") 2>&1 | grep -o 'running tasks' || true)"
mv "$REFS_DIR/api" "$REFS_DIR/api.moved"
check "missing clone is skipped with a warning" "missing" "$(refs_override refp 2>&1 >/dev/null | grep -o missing)"
check "missing clone leaves no override" "" "$(refs_override refp 2>/dev/null)"
mv "$REFS_DIR/api.moved" "$REFS_DIR/api"
cmd_ref rm refp api >/dev/null
check "ref rm drops it from the list" "" "$(project_var refp REFS)"
check "ref rm removes the override" no "$([ -f "$(refs_file refp)" ] && echo yes || echo no)"
check "ref rm keeps the clone" yes "$([ -d "$REFS_DIR/api/.git" ] && echo yes || echo no)"
check "ref rm of an unmounted ref refused" "not mounted" "$( (cmd_ref rm refp api) 2>&1 | grep -o 'not mounted' || true)"
# The same repository under another name (proj new, add).
for u in acme/Web https://github.com/acme/web.git git@github.com:acme/web.git ssh://git@github.com/acme/web https://tok@github.com/acme/web/ ssh://git@github.com:22/acme/web.git; do
  check "repo key: $u" github.com/acme/web "$(repo_key "$u")"
done
check "repo key: another host stays apart" gitlab.com/acme/web "$(repo_key https://gitlab.com/acme/web)"
( ws="$(cd "$(mktemp -d)" && pwd -P)"; WORKSPACE_ROOT="$ws"; REFS_DIR="$ws/refs"; HARNESS_DIR="$ws/harness"; mkdir "$ws/shop"
  mk() { git init -q "$ws/$1"; git -C "$ws/$1" remote add origin "https://github.com/acme/$2"; }
  dc() { echo "dc $*"; }; docker() { :; }; sync_lsp() { :; }; fetch_repo() { [ -d "$1" ] || { echo "cloned $2"; mkdir -p "$1"; }; }
  n() { (cmd_new "$@" --account a) 2>&1 || true; }
  mkdir -p "$(account_dir a)"; echo t > "$(account_dir a)/claude.token"
  mk web web.git; mk web/sub sub; mk shop/api api; mk refs/lib lib; mk harness harness
  check "new: finds the folder under another name and registers it" "1 1 0" "$(o="$(n site --repo git@github.com:Acme/web.git)"; echo "$(echo "$o" | grep -c "project 'web' ready") $(echo "$o" | grep -c '^dc web up') $(echo "$o" | grep -c cloned)")"
  check "new: a registered one is only started" "dc web up -d|already here: project 'web' ($(tilde "$ws/web"))" "$(n site --repo acme/web | tr '\n' '|' | sed 's/|$//')"
  check "new: not while a task runs there" 0 "$( (running_tasks() { echo x; }; n web --repo acme/web) | grep -c '^dc')"
  check "new: a repo inside a workspace opens the workspace" "1 $ws/shop" "$(n api --repo acme/api | grep -c "project 'shop' ready") $(project_var shop PROJECT_DIR)"
  check "new: other repos, submodules, references and the harness are cloned" 4 "$(for r in other sub lib harness; do n "x-$r" --repo "acme/$r"; done | grep -c cloned)"
  check "new: --allow-copy clones" 1 "$(n copy --repo acme/web --allow-copy | grep -c cloned)"
  check "add: says where the repo is" 1 "$( (cmd_add shop web --repo acme/web) 2>&1 | grep -c 'already at .*/web ')"
  mk two-a two; mk two-b two
  check "new: several unregistered folders, the user picks" 1 "$(n two --repo acme/two | grep -c 'two-a two-b. Pick one')"
  check "new: the folder of that name is picked" 1 "$(n two-b --repo acme/two | grep -c "project 'two-b' ready")"
  check "new: then the registered one wins" 1 "$(n two-a --repo acme/two | grep -c "already here: project 'two-b'")"
  for p in web shop copy two-b x-other x-sub x-lib x-harness; do rm -f "$(env_file "$p")"; done
  rm -rf "$ws" "$(account_dir a)"; [ "$fails" = 0 ] ) || fails=$((fails + 1))
check "project name refs is reserved" reserved "$( (cmd_new Refs) 2>&1 | grep -o reserved || true)"
eval "$(declare -f dc_real | sed '1s/^dc_real /dc /')"; rm -rf "$o" "$(dirname "$REFS_DIR")"

check "task refuses an unknown option" "unknown option: --here" "$( (cmd_task demo --here hi) 2>&1 | grep -o 'unknown option: --here' || true)"
# Help: one command's entries only, every command listed, --help never runs the command.
check "help <command> shows only that command" "proj reply" "$(usage reply | awk '{print $1, $2}')"
check "help <command> includes its options" 1 "$(usage task | grep -c -- '--worktree')"
check "help stops at the next command" 0 "$(usage task | grep -c 'proj reply' || true)"
check "help finds commands listed together" 1 "$(usage shell | wc -l | tr -d ' ')"
check "help for an unknown command" "no such command: nope" "$( (usage nope) 2>&1 | grep -o 'no such command: nope' || true)"
for c in $(declare -F | sed -n 's/^declare -f cmd_//p'); do
  check "help lists $c" yes "$( (usage "$c") >/dev/null 2>&1 && echo yes || echo no)"
done
check "<command> --help prints help and runs nothing" "proj build" "$( (docker() { echo ran; }; main build --help) | awk '{print $1, $2}')"
# proj build passes an exact Claude Code version, so a cached "latest" layer is not reused.
check "claude code version from npm" 9.8.7 "$( (curl() { echo '{"version":"9.8.7"}'; }; claude_code_latest) )"
check "claude code version: latest when npm fails" latest "$( (curl() { return 22; }; claude_code_latest) )"
check "build passes the version to every image" 4 "$( (docker() { echo "$*"; }; claude_code_latest() { echo 9.8.7; }; cmd_build) | grep -c 'CLAUDE_CODE_VERSION=9.8.7' || true)"
check "task --model needs a value" "--model takes" "$( (cmd_task demo --model) 2>&1 | grep -o -- '--model takes' || true)"
check "task --model does not take the next option" "--model takes" "$( (cmd_task demo --model --worktree hi) 2>&1 | grep -o -- '--model takes' || true)"
check "task --model is refused with --codex" "does not go with --codex" "$( (cmd_task demo --codex --model opus hi) 2>&1 | grep -o 'does not go with --codex' || true)"
# --model is kept in the task's meta: its launches (also replies) use it, else the project's model, else none.
w="$(mktemp -d)"; cp "$(env_file demo)" "$w/env.bak"; set_var demo PROJECT_DIR "$w"
( can_launch() { :; }; launch() { cp "$1/meta" "$w/meta.out"; rm -rf "$1"; }; cmd_task demo --model opus hi )
check "task --model is recorded in meta" opus "$(sed -n 's/^MODEL=//p' "$w/meta.out")"
( can_launch() { :; }; launch() { cp "$1/meta" "$w/meta.out"; rm -rf "$1"; }; cmd_task demo hi )
check "task without --model records none" "" "$(sed -n 's/^MODEL=//p' "$w/meta.out")"
launched_model() { # launched_model <task model> <project model> [session]: the --model that reaches claude
  local t="$w/m1"; mkdir -p "$t"; printf 'PROJECT=demo\nWORKDIR=%s\n' "$w" > "$t/meta"; echo hi > "$t/prompt.txt"
  [ -z "$1" ] || echo "MODEL=$1" >> "$t/meta"
  set_var demo MODEL "$2"
  ( can_launch() { :; }; refresh_harness() { :; }; refresh_refs() { :; }; knowledge_ready() { :; }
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

# Actions settings: names the workflows read vs names registered (fake gh; values never asked for).
w="$(mktemp -d)"; git init -q "$w"; git -C "$w" remote add origin https://github.com/o/shop.git; mkdir -p "$w/.github/workflows"
cat > "$w/.github/workflows/cd.yml" <<'YML'
# Settings: a variable is read as vars.NAME, a secret as secrets.NAME
env: { USER: "${{ vars.DOCKERHUB_USERNAME }}", HOST: "${{ secrets.EC2_HOST }}", DIR: "${{ vars.DEPLOY_DIR }}" }
run: echo "${{ vars.DOCKER_SUDO || 'false' }}" "${{ vars.AWS_ROLE_ARN != '' }}"
steps: [{ with: { password: "${{ secrets.DOCKERHUB_TOKEN }}", token: "${{ secrets.GITHUB_TOKEN }}", key: "${{ secrets.EC2_SSH_KEY }}" } }]
YML
gh() {
  case "$*" in
    "variable list -R o/shop --json"*) echo DOCKERHUB_USERNAME ;;
    "secret list -R o/shop --json"*) printf 'DOCKERHUB_TOKEN\nDEPLOY_DIR\n' ;;
    "api repos/o/shop/environments"*) echo prod ;;
    "secret list -R o/shop -e prod"*) echo EC2_HOST ;;
    *value*) echo "VALUE ASKED: $*" ;;
    *organization-*) echo '{"message":"Validation Failed","status":"422"}'; return 1 ;;
    *) return 0 ;;
  esac
}
cp "$(env_file demo)" "$w.env.bak"; set_var demo PROJECT_DIR "$w"
out="$(cmd_actions demo 2>&1)" && rc=0 || rc=$?
check "actions: repo variable found" yes "$(printf '%s\n' "$out" | grep -qE '^ok +vars +DOCKERHUB_USERNAME +repo' && echo yes || echo no)"
check "actions: environment secret found" yes "$(printf '%s\n' "$out" | grep -qE '^ok +secrets +EC2_HOST +env:prod' && echo yes || echo no)"
check "actions: variable registered as secret" yes "$(printf '%s\n' "$out" | grep -qE '^WRONG +vars +DEPLOY_DIR .*as secret' && echo yes || echo no)"
check "actions: missing secret listed" yes "$(printf '%s\n' "$out" | grep -qE '^MISSING +secrets +EC2_SSH_KEY' && echo yes || echo no)"
check "actions: GITHUB_TOKEN is built in" no "$(printf '%s\n' "$out" | grep -q GITHUB_TOKEN && echo yes || echo no)"
check "actions: exit 1 when something is missing" 1 "$rc"
check "actions: defaulted variable is not missing" yes "$(printf '%s\n' "$out" | grep -qE '^default +vars +DOCKER_SUDO' && echo yes || echo no)"
check "actions: optional variable is not missing" yes "$(printf '%s\n' "$out" | grep -qE '^default +vars +AWS_ROLE_ARN' && echo yes || echo no)"
check "actions: commented example names skipped" no "$(printf '%s\n' "$out" | grep -qE ' NAME( |$)' && echo yes || echo no)"
check "actions: API error body is not a name" no "$(printf '%s\n' "$out" | grep -q 'Validation' && echo yes || echo no)"
check "actions: no value asked" no "$(printf '%s\n' "$out" | grep -q 'VALUE ASKED' && echo yes || echo no)"
unset -f gh; cp "$w.env.bak" "$(env_file demo)"; rm -rf "$w" "$w.env.bak"

# Images by code: Cargo.toml → rust, package.json → web, both → rust-web; switching only adds.
w="$(mktemp -d)"; mkdir -p "$w/api" "$w/fe"
check "image: nothing → base" agent-hub:base "$(image_for "$w")"
touch "$w/fe/package.json"
check "image: package.json → web" agent-hub:web "$(image_for "$w")"
touch "$w/api/Cargo.toml"
check "image: both → rust-web" agent-hub:rust-web "$(image_for "$w")"
check "image: rust only" agent-hub:rust "$(image_for "$w/api")"
check "union: rust + web repo" agent-hub:rust-web "$(image_union agent-hub:rust agent-hub:web)"
check "union: never drops a part" agent-hub:rust "$(image_union agent-hub:rust agent-hub:base)"
check "union: user image kept" my/img:1 "$(image_union my/img:1 agent-hub:rust)"
rm -rf "$w"

# rust-analyzer LSP plugin follows the image, when its marketplace is on the host.
printf 'PROJECT_NAME=lsp\nPROJECT_DIR=/w/lsp\nIMAGE=agent-hub:rust\n' > "$(env_file lsp)"
check "lsp: no marketplace, only a note" "proj plugin source add anthropics/claude-plugins-official" "$(sync_lsp lsp | grep -o 'proj plugin source add anthropics/claude-plugins-official')"
mkdir -p "$PLUGINS_DIR/claude-plugins-official/.claude-plugin"
echo '{"name":"claude-plugins-official","plugins":[{"name":"rust-analyzer-lsp","source":"./plugins/rust-analyzer-lsp","strict":false}]}' > "$PLUGINS_DIR/claude-plugins-official/.claude-plugin/marketplace.json"
mkdir -p "$PLUGINS_DIR/claude-plugins-official/plugins/rust-analyzer-lsp/.claude-plugin"; echo '{"name":"rust-analyzer-lsp"}' > "$PLUGINS_DIR/claude-plugins-official/plugins/rust-analyzer-lsp/.claude-plugin/plugin.json"
sync_lsp lsp >/dev/null
check "lsp: on for rust, loaded from its folder" rust-analyzer-lsp@claude-plugins-official "$(jq -r '.env.AGENT_HUB_PLUGINS' "$(settings_file lsp)")"
check "lsp: second sync changes nothing" "" "$(sync_lsp lsp)"
set_var lsp IMAGE agent-hub:web; sync_lsp lsp
check "lsp: off without rust" null "$(jq -r '.env.AGENT_HUB_PLUGINS' "$(settings_file lsp)")"
check "lsp: harness stays on" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$(settings_file lsp)")"
rm -rf "$PLUGINS_DIR/claude-plugins-official"

# Build queue volume (image/heavy): made once, writable for every container's user.
( docker() { echo "$*" >> "$AGENT_HUB_HOME/slots.log"; [ "$1 $2" != "volume inspect" ] || [ -f "$AGENT_HUB_HOME/slots.there" ]; }
  slots_volume agent-hub:base; : > "$AGENT_HUB_HOME/slots.there"; slots_volume agent-hub:base )
check "slots volume: created and opened once" "1 1" "$(grep -c '^volume create agent-hub-slots' "$AGENT_HUB_HOME/slots.log") $(grep -c 'agent-hub:base 1777 /slots' "$AGENT_HUB_HOME/slots.log")"

# knowledge MCP (proj knowledge): per-project tokens, the server's config, network joins. docker is stubbed.
dlog="$AGENT_HUB_HOME/docker.log"; : > "$dlog"; krun=no
docker() { echo "$*" >> "$dlog"; case "$1" in image) return 1 ;; inspect) [ "$krun" = yes ] && [ "${3:-}" = '{{.State.Running}}' ] && echo true; return 0 ;; esac; return 0; }
check "knowledge: needs KNOWLEDGE_REPO" "KNOWLEDGE_REPO" "$( (KNOWLEDGE_REPO=; knowledge_src) 2>&1 | grep -o 'KNOWLEDGE_REPO' | head -1)"
KNOWLEDGE_REPO=o/knowledge
printf 'PROJECT_NAME=kp\nPROJECT_DIR=/w/kp\n' > "$(env_file kp)"
printf 'PROJECT_NAME=kq\nPROJECT_DIR=/w/kq\n' > "$(env_file kq)"
kcfg="$KNOWLEDGE_DIR/mcp.config.json"
knowledge_set kp on >/dev/null
tok="$(cat "$(knowledge_token_file kp)")"
check "knowledge on: 48 hex token" yes "$(printf '%s' "$tok" | grep -qE '^[0-9a-f]{48}$' && echo yes || echo no)"
check "knowledge on: token file is 600" "-rw-------" "$(ls -l "$(knowledge_token_file kp)" | cut -c1-10)"
check "knowledge on: config readable by the server (hashes only)" "-rw-r--r--" "$(ls -l "$kcfg" | cut -c1-10)"
check "knowledge on: internal by default" internal "$(project_var kp KNOWLEDGE)"
check "config: client in server format" "kp internal false ops" "$(jq -r '.clients[0] | "\(.name) \(.maxSensitivity) \(.propose) \(.spaces[0])"' "$kcfg")"
check "config: sha256 of the project token" "$(printf '%s' "$tok" | shasum -a 256 | cut -d' ' -f1)" "$(jq -r '.clients[0].tokenSha256' "$kcfg")"
check "config: no plain token" null "$(jq -r '.clients[0].token' "$kcfg")"
check "config: token not in the file" 0 "$(grep -c "$tok" "$kcfg" || true)"
check "config: proposal section always there" "o/knowledge KNOWLEDGE_GITHUB_TOKEN 5" "$(jq -r '.proposal | "\(.repo) \(.tokenEnv) \(.maxPerHour)"' "$kcfg")"
check "config: listens inside the container" "0.0.0.0 8787" "$(jq -r '"\(.bind) \(.port)"' "$kcfg")"
check "config: project without knowledge left out" 1 "$(jq '.clients | length' "$kcfg")"
knowledge_set kp on --max confidential --propose >/dev/null
check "on again: confidential and propose" "confidential true" "$(jq -r '.clients[0] | "\(.maxSensitivity) \(.propose)"' "$kcfg")"
check "on again: token kept" "$tok" "$(cat "$(knowledge_token_file kp)")"
check "bad --max refused" "internal or confidential" "$( (knowledge_set kp on --max secret) 2>&1 | grep -o 'internal or confidential')"
knowledge_set kp rotate >/dev/null
check "rotate: new token" no "$([ "$(cat "$(knowledge_token_file kp)")" = "$tok" ] && echo yes || echo no)"
check "rotate: config follows" "$(token_sha256 "$(knowledge_token_file kp)")" "$(jq -r '.clients[0].tokenSha256' "$kcfg")"
check "rotate refused while off" "knowledge is off" "$( (knowledge_set kq rotate) 2>&1 | grep -o 'knowledge is off')"
check "refused while a task runs" "running tasks" "$( (running_tasks() { echo t; }; knowledge_set kp off) 2>&1 | grep -o 'running tasks')"
knowledge_set kq on >/dev/null
check "two projects, two clients" "kp kq" "$(jq -r '[.clients[].name] | sort | join(" ")' "$kcfg")"
check "tokens differ per project" no "$([ "$(cat "$(knowledge_token_file kp)")" = "$(cat "$(knowledge_token_file kq)")" ] && echo yes || echo no)"
krun=yes; : > "$dlog"
knowledge_attach kp
check "attach: joins the project network" 1 "$(grep -c '^network connect proj-kp_default knowledge-mcp$' "$dlog")"
knowledge_set kq off >/dev/null
check "off: token revoked" "" "$(cat "$(knowledge_token_file kq)")"
check "off: out of the config" "kp" "$(jq -r '[.clients[].name] | join(" ")' "$kcfg")"
check "off: server restarted for the new config" 1 "$(grep -c '^restart knowledge-mcp$' "$dlog")"
check "off: leaves the project network" 1 "$(grep -c '^network disconnect proj-kq_default knowledge-mcp$' "$dlog")"
: > "$dlog"; ensure_settings kp
dc kp up -d >/dev/null
check "dc up joins the server again" 1 "$(grep -c '^network connect proj-kp_default knowledge-mcp$' "$dlog")"
: > "$dlog"; dc kp down >/dev/null
check "dc down detaches the server first" "network disconnect proj-kp_default knowledge-mcp" "$(grep -v '^inspect' "$dlog" | head -1)"
printf 'PROJECT_NAME=kn\nPROJECT_DIR=/w/kn\n' > "$(env_file kn)"; ensure_settings kn
dc kn up -d >/dev/null
check "dc makes an empty secret for projects without knowledge" "-rw------- 0" "$(ls -l "$(knowledge_token_file kn)" | awk '{print substr($1, 1, 10), $5}')"
check "no knowledge: server not joined" 0 "$(grep -c '^network connect proj-kn_default' "$dlog" || true)"

# proj relay: a read-only key per project. curl is a stub: no test calls a server.
curl() { cat > "$AGENT_HUB_HOME/relay.header"; echo "$*" > "$AGENT_HUB_HOME/relay.args"; printf '%s' "${rcode:-200}"; }
export RELAY_TEST_STDIN=1; RELAY_URL=https://relay.test; ro=ro-key-0123456789abcdef
docker() { [ "$1" != compose ] || echo "url=$RELAY_URL file=$RELAY_TOKEN_FILE $*" >> "$dlog"; }
rl() { (cmd_relay "$@") 2>&1 || true; }
: > "$dlog"; o="$(echo "Authorization: Bearer $ro" | rl kp kn on)"
check "relay on: several projects, one key, 600" "$ro $ro -rw-------" "$(cat "$(relay_token_file kp)") $(cat "$(relay_token_file kn)") $(ls -l "$(relay_token_file kn)" | cut -c1-10)"
check "relay on: container gets address and key file" 1 "$(grep -c "^url=https://relay.test file=$(relay_token_file kn) .*proj-kn .* up -d" "$dlog")"
check "relay on: key is not printed or in arguments" 0 "$(cat "$dlog" "$AGENT_HUB_HOME/relay.args" - <<<"$o" | grep -c "$ro" || true)"
check "relay on: checked with the header" "Authorization: Bearer $ro" "$(cat "$AGENT_HUB_HOME/relay.header")"
check "relay: lists projects" "kn kp" "$(echo $(rl))"
check "relay: agents are told, others not" "1 0" "$(relay_note kp | grep -c '`relay search' || true) $(relay_note kq | grep -c relay || true)"
mkdir -p "$(hub_dir)/projects/kp"; printf -- '- relay: `living/a`, living/b\n' > "$(hub_dir)/projects/kp/HUB.md"
check "relay: the space HUB.md names; none when several or no file" "living []" "$(relay_space kp) $(echo 'relay: other/c' >> "$(hub_dir)/projects/kp/HUB.md"; echo "[$(relay_space kp)$(relay_space kq)]")"
check "relay: key is redacted in transcripts" 1 "$(secret_values kp 2>/dev/null | grep -cxF "$ro")"
check "relay on: refused key is not stored" "1 $ro" "$(echo other-key-9876543210 | rcode=401 rl kp on | grep -c 'nothing stored') $(cat "$(relay_token_file kp)")"
echo "Authorization: Bearer hub-key-0123456789" > "$AGENT_HUB_HOME/hubkey"
check "relay on: the hub's key is refused" 1 "$(echo hub-key-0123456789 | RELAY_AUTH_FILE="$AGENT_HUB_HOME/hubkey" rl kq on | grep -c "hub's key")"
check "relay: not while a task runs" 1 "$(echo "$ro" | (running_tasks() { echo x; }; rl kp on) | grep -c 'running tasks')"
: > "$dlog"; rl kp off >/dev/null
check "relay off: key gone, no address" "0 1" "$(wc -c < "$(relay_token_file kp)" | tr -d ' ') $(grep -c '^url= .*proj-kp .* up -d' "$dlog")"
unset -f docker curl; unset RELAY_TEST_STDIN; RELAY_URL=; rm -f "$(relay_token_file kn)"; KNOWLEDGE_REPO=

# Host pulls of GitHub repos use the host's gh login (no `gh auth setup-git` needed).
if command -v gh >/dev/null 2>&1; then
  check "host git: gh credential helper for github.com" "!$(command -v gh) auth git-credential" "$(host_git config --get credential.https://github.com.helper)"
fi

# Before a task: the harness checkout is pulled (at most every 5 min) and its commit goes into the task's meta.
o="$(mktemp -d)"; git init -q --bare -b main "$o/h.git"; git clone -q "$o/h.git" "$o/w" 2>/dev/null
git -C "$o/w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m one; git -C "$o/w" push -q origin HEAD:main
git clone -q "$o/h.git" "$o/harness"
printf 'PROJECT_NAME=hz\nHARNESS_DIR=%s\n' "$o/harness" > "$(env_file hz)"; td="$o/task"; mkdir -p "$td"; : > "$td/meta"
git -C "$o/w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two; git -C "$o/w" push -q origin HEAD:main
check "harness: pulled before the task, change reported" yes "$(refresh_harness hz "$td" | grep -q ' → ' && echo yes || echo no)"
check "harness: checkout at the remote commit" "$(git -C "$o/w" rev-parse HEAD)" "$(git -C "$o/harness" rev-parse HEAD)"
check "harness: commit in the task meta" "$(git -C "$o/harness" rev-parse --short HEAD)" "$(meta "$td" HARNESS)"
git -C "$o/w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m three; git -C "$o/w" push -q origin HEAD:main
refresh_harness hz "$td" >/dev/null
check "harness: second task within 5 min shares the pull" no "$([ "$(git -C "$o/harness" rev-parse HEAD)" = "$(git -C "$o/w" rev-parse HEAD)" ] && echo yes || echo no)"
rm -f "$o/harness/.git/agent-hub-pulled"; git -C "$o/harness" remote set-url origin "file://$o/gone.git"
check "harness: failed pull warns, task goes on" "could not update harness" "$(refresh_harness hz "$td" 2>&1 >/dev/null | grep -o 'could not update harness')"
rm -rf "$o"

# Image older than image/ in this checkout (pulled, not rebuilt): warn at task start and in plugin ls.
want="$(image_rev)"; ilab="$want"; clab="$want"; iname=agent-hub:base; running=true; pdirs="/opt/harness/plugins"
docker() {
  case "$1 $2" in
    "image inspect") echo "${ilab:-<no value>}" ;;
    "container inspect") echo "${clab:-<no value>}" ;;
    "inspect -f")
      case "$3" in *Config.Image*) echo "$iname" ;; *State.Running*) echo "$running" ;; *) echo "${clab:-<no value>}" ;; esac ;;
    "exec "*) [ -n "$pdirs" ] && printf '%s\n' $pdirs || return 126 ;;
  esac
}
check "image rev: tree of image/" yes "$(printf '%s' "$want" | grep -qE '^[0-9a-f]{40}$' && echo yes || echo no)"
check "stale: current image and container, no warning" "" "$(image_stale p1 2>&1)"
clab=old
check "stale: container predates the image" "proj up p1" "$(image_stale p1 2>&1 | grep -o 'proj up p1')"
ilab=""
check "stale: image built before labels" "run proj build" "$(image_stale p1 2>&1 | grep -o 'run proj build')"
ilab=old; clab=old
check "stale: image from an older image/" "run proj build" "$(image_stale p1 2>&1 | grep -o 'run proj build')"
iname=my/own:1
check "stale: user's own image not checked" "" "$(image_stale p1 2>&1)"
iname=agent-hub:base; ilab="$want"; clab="$want"
check "plugin ls: what really loads" "  loads: /opt/harness/plugins" "$(plugin_ls p1 2>&1 | grep loads)"
pdirs=""
check "plugin ls: old image cannot load" yes "$(plugin_ls p1 2>&1 | grep -q 'loads: nothing: this image cannot load' && echo yes || echo no)"
running=false
check "plugin ls: stopped container, settings only" 0 "$(plugin_ls p1 2>&1 | grep -c loads || true)"
unset -f docker

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
