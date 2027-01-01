#!/bin/bash
# lib/usage.sh. Alone: bash tests/proj.test.sh usage
. "$(dirname "$0")/setup.sh"

# Usage comes from the newest rate_limit_event of the account's tasks; past windows count as 0.
u="$AGENT_HUB_HOME/tasks/demo/u1"; mkdir -p "$u"; printf 'PROJECT=demo\nACCOUNT=acct\n' > "$u/meta"
future=$(( $(date +%s) + 3600 )); past=$(( $(date +%s) - 60 ))
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.97,"resetsAt":%s,"status":"allowed"},"seven_day":{"utilization":0.4,"resetsAt":%s,"status":"allowed"}}}}\n' "$future" "$past" > "$u/log.jsonl"
check "5h usage shown as percent" yes "$(usage_line acct | grep -q '5h 97%' && echo yes || echo no)"
check "expired 7d window counts as 0" yes "$(usage_line acct | grep -q '7d 0%' && echo yes || echo no)"
usage_ok() { [ -z "$(USAGE_PLAN_MAX=1 room "$1" small "")" ]; }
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

# A task that went on with another account: its log so far stays the old account's data, not the new one's.
sleep 1; s="$AGENT_HUB_HOME/tasks/demo/s1"; mkdir -p "$s"; printf 'PROJECT=demo\nACCOUNT=full\nACCOUNT=other\n' > "$s/meta"
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.99,"resetsAt":%s,"status":"rejected"}}}}\n' "$future" > "$s/log.jsonl"
usage_switch "$s" full other
check "account switch: limit stays with the old account" yes "$(usage_line full | grep -q '5h 99%' && echo yes || echo no)"
check "account switch: new account is not blocked by it" "usage: no data yet" "$(usage_line other)"
printf '{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.11,"resetsAt":%s,"status":"allowed"}}}}\n' "$future" >> "$s/log.jsonl"
check "account switch: new account's own events count" yes "$(usage_line other | grep -q '5h 11%' && echo yes || echo no)"
rm -rf "$s"

# A Codex task's log has no Claude limits and must not hide the account's last Claude data.
sleep 1; c="$AGENT_HUB_HOME/tasks/demo/c1"; mkdir -p "$c"; printf 'PROJECT=demo\nACCOUNT=acct\nAGENT=codex\n' > "$c/meta"
echo '{"type":"thread.started","thread_id":"th"}' > "$c/log.jsonl"
check "codex task log is not a Claude usage source" yes "$(usage_line acct | grep -q '5h 2%' && echo yes || echo no)"
rm -rf "$c"

# Codex accounts: main and old, both logged in.
mkdir -p "$HUB/accounts/acct" "$HUB/helpers/codex/main" "$HUB/helpers/codex/old"
echo '{}' > "$HUB/helpers/codex/main/auth.json"; echo '{}' > "$HUB/helpers/codex/old/auth.json"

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
check "proj usage: the account of the hub is marked" 1 "$(HUB_ACCOUNT=acct cmd_usage | grep -c '^  acct .*(hub)')"

check "model --codex: default, set, reset one" "demo codex model: default, effort: default|demo codex model: gpt-a, effort: high|demo codex model: default, effort: high|" \
  "$({ cmd_model demo --codex; cmd_model demo --codex gpt-a --effort high; cmd_model demo --codex -; } | tr '\n' '|')"
check "model --codex: refuses a bad level, leaves Claude's model" "takes a level []" "$( (cmd_model demo --codex --effort 'a b') 2>&1 | grep -o 'takes a level' || true) [$(project_var demo MODEL)]"
finish
