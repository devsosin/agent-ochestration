#!/bin/bash
# lib/relay.sh. Alone: bash tests/proj.test.sh relay
. "$(dirname "$0")/setup.sh"

# proj relay: a read-only key per project. curl is a stub: no test calls a server.
curl() { cat > "$AGENT_HUB_HOME/relay.header"; echo "$*" > "$AGENT_HUB_HOME/relay.args"; printf '%s' "${rcode:-200}"; }
dlog="$AGENT_HUB_HOME/docker.log"
for n in kp kq kn; do printf 'PROJECT_NAME=%s\nPROJECT_DIR=/w/%s\n' "$n" "$n" > "$(env_file "$n")"; done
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
check "relay: agents read the writing rules before Korean text" "1 0" "$(relay_note kp | grep -c 'Before you write any Korean text.*`relay common/writing`' || true) $(relay_note kq | grep -c writing || true)"
check "relay: agents know what is in the development space" "1 0" "$(relay_note kp | grep -c 'space development;' || true) $(relay_note kq | grep -c development || true)"
mkdir -p "$(hub_dir)/projects/kp"
space() { printf "$1" > "$(hub_dir)/projects/kp/HUB.md"; echo "[$(relay_space kp)]"; }
check "relay space: one" "[living]" "$(space '## 현재\n- relay: `living/a`, living/b\nrelay: living/c\n')"
check "relay space: two, the first line's" "[living]" "$(space 'relay: living/a\nrelay: development/b\nrelay: living/c\n')"
check "relay space: two the other way round" "[development]" "$(space 'relay: development/b\nrelay: living/a\n')"
check "relay space: two in one line" "[living]" "$(space 'relay: living/a, development/b\n')"
check "relay space: no relay line, no file" "[] []" "$(space '## 현재\n- 베타\n') [$(relay_space kq)]"
check "relay: key is redacted in transcripts" 1 "$(secret_values kp 2>/dev/null | grep -cxF "$ro")"
check "relay on: refused key is not stored" "1 $ro" "$(echo other-key-9876543210 | rcode=401 rl kp on | grep -c 'nothing stored') $(cat "$(relay_token_file kp)")"
echo "Authorization: Bearer hub-key-0123456789" > "$AGENT_HUB_HOME/hubkey"
check "relay on: the hub's key is refused" 1 "$(echo hub-key-0123456789 | RELAY_AUTH_FILE="$AGENT_HUB_HOME/hubkey" rl kq on | grep -c "hub's key")"
check "relay: not while a task runs" 1 "$(echo "$ro" | (running_tasks() { echo x; }; rl kp on) | grep -c 'running tasks')"
: > "$dlog"; rl kp off >/dev/null
check "relay off: key gone, no address" "0 1" "$(wc -c < "$(relay_token_file kp)" | tr -d ' ') $(grep -c '^url= .*proj-kp .* up -d' "$dlog")"
# proj helper relay: a key per Codex account.
mkdir -p "$HUB/helpers/codex/main" "$HUB/helpers/codex/two"; kf="$(helper_relay_file main)"; ak=acct-key-0123456789abcdef
hr() { (cmd_helper relay "$@") 2>&1 || true; }
o="$(echo "Bearer $ak" | hr codex main on)"
check "helper relay on: stored, 600, not printed" "$ak -rw------- 0" "$(cat "$kf") $(ls -l "$kf" | cut -c1-10) $(echo "$o" | grep -c "$ak" || true)"
check "helper relay: lists accounts" main "$(hr)"
check "helper relay: an unknown account" 1 "$(hr codex nope on </dev/null | grep -c usage)"
check "helper relay on: another account's, the hub's, a project's key are refused" "1 1 1 no" \
  "$(echo "$ak" | hr codex two on | grep -c 'in use already') $(echo hub-key-0123456789 | RELAY_AUTH_FILE="$AGENT_HUB_HOME/hubkey" hr codex two on | grep -c "hub's key") $(echo "$ro" | hr codex two on | grep -c 'in use already') $([ -e "$(helper_relay_file two)" ] && echo yes || echo no)"
check "relay on: an account's key is refused" 1 "$(echo "$ak" | rl kq on | grep -c 'in use already')"
check "helper relay: key is redacted in transcripts" 1 "$(secret_values kp 2>/dev/null | grep -cxF "$ak")"
check "helper relay off" "no " "$(hr codex main off >/dev/null; [ -e "$kf" ] && echo yes || echo no) $(hr)"
unset -f docker curl space; unset RELAY_TEST_STDIN; RELAY_URL=; rm -f "$(relay_token_file kn)"

finish
