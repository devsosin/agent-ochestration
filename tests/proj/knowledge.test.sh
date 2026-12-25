#!/bin/bash
# lib/knowledge.sh. Alone: bash tests/proj.test.sh knowledge
. "$(dirname "$0")/setup.sh"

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

eval "$(declare -f dc_real | sed '1s/^dc_real /dc /')"; rm -rf "$o" "$(dirname "$REFS_DIR")"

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

finish
