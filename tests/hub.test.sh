#!/bin/bash
# The hub agent's hook (hub/hooks/hub-notes) fed fake Claude Code hook input. Runs under macOS /bin/bash 3.2.
set -euo pipefail
N="$(cd "$(dirname "$0")/../hub/hooks" && pwd)/hub-notes"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }

mkdir -p "$T/projects" "$T/tasks/smoke/t1" "$T/hub/projects/smoke" "$T/w/old"
echo "PROJECT_DIR=$T/w/smoke" > "$T/projects/smoke.env"; echo "PROJECT_DIR=$T/w/old" > "$T/projects/old.env"; echo "PROJECT_DIR=$T/w/new" > "$T/projects/new.env"
notes="$T/hub/projects/smoke/HUB.md"; printf '## 지침\n- PR은 develop으로\n' > "$notes"
input() { jq -nc --arg s "${SID:-s1}" --arg c "$1" --argjson r "${2:-{\}}" '{session_id: $s, tool_name: "Bash", tool_input: {command: $c}, tool_response: $r}'; }
pre() { input "$1" | "$N" pre "$T" 2>&1 && echo "[allow]" || echo "[deny]"; }
ends() { printf '%s\n' "$1" | tail -1; }
post() { input "$@" | "$N" post "$T" | jq -r '.hookSpecificOutput.additionalContext // empty'; }
prompt() { jq -nc '{session_id: "s1", prompt: "x"}' | "$N" prompt "$T"; }

long="$(printf 'proj task smoke --model opus - <<%sEOF%s\nDo it.\nproj task old is prose\nEOF' "'" "'")"
r="$(pre "$long")"
check "first task is held back" "[deny]" "$(ends "$r")"
check "the message carries the user's instructions" yes "$(printf '%s' "$r" | grep -q 'PR은 develop으로' && echo yes || echo no)"
check "the same command then goes through" "[allow]" "$(pre "$long")"
check "ask and reply of a seen project pass" "[allow][allow]" "$(pre 'proj ask smoke codex "q"')$(pre 'proj reply t1 "more"')"
check "another chat sees it again, also through reply" "[deny]" "$(ends "$(SID=s2 pre 'proj reply t1 "more"')")"
echo '- 새 지침' >> "$notes"
check "a changed file is shown again" "[deny]" "$(ends "$(pre 'cd /x && proj task smoke "y"')")"
check "and passes after that" "[allow]" "$(pre 'proj task smoke "y"')"
jq -nc '{session_id: "s1", source: "compact"}' | "$N" forget "$T"
check "shown again after a compaction" "[deny]" "$(ends "$(pre 'proj task smoke "y"')")"
check "no HUB.md: passes" "[allow]" "$(pre 'proj task new "y"')"
check "unknown project, other commands pass" "[allow][allow][allow]" "$(pre 'proj task nope "y"')$(pre 'proj status smoke')$(pre 'git -C x log')"
echo old > "$T/w/old/HUB.md"
r="$(pre 'proj task old "y"')"
check "HUB.md in the project folder is pointed at" yes "$(printf '%s' "$r" | grep -q "$T/w/old/HUB.md" && echo yes || echo no)"
check "broken input passes" "[allow]" "$(echo nope | "$N" pre "$T" && echo '[allow]' || echo '[deny]')"

check "prompt: asks to record first" yes "$(prompt | jq -r .hookSpecificOutput.additionalContext | grep -q 'HUB.md first' && echo yes || echo no)"
touch -t 202001010000 "$notes"
check "after delegating without an update: asks" yes "$(post 'proj task smoke "y"' | grep -q "$notes" && echo yes || echo no)"
check "asks once per user message" "" "$(post 'proj reply t1 "y"')"
sleep 1; prompt >/dev/null; sleep 1; echo '- z' >> "$notes"
check "file written in this turn: silent" "" "$(post 'proj task smoke "y"')"
sleep 1; prompt >/dev/null
check "failed delegation: silent" "" "$(post 'proj task smoke "y"' '"Error: Exit code 1"')"
check "project without a file is asked too" yes "$(post 'proj task new "y"' | grep -q 'projects/new/HUB.md' && echo yes || echo no)"
edit() { jq -nc --arg f "$1" '{session_id: "s1", tool_name: "Edit", tool_input: {file_path: $f}, tool_response: {}}' | "$N" post "$T"; }
check "small file: silent" "" "$(edit "$notes")"
head -c 5000 /dev/zero | tr '\0' x >> "$notes"
check "large file: compact it" yes "$(edit "$notes" | grep -q 'Compact it now' && echo yes || echo no)"
check "other files: silent" "" "$(edit /x/a.md)"

# Relay documents named in HUB.md. curl is a fake: no test reaches a server.
mkdir -p "$T/bin" "$T/relay" "$T/hub/projects/rel" "$T/projects"
cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE/calls"
out=""; url=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift ;; -m|-w|-H|--proto) shift ;; -*) ;; *) url="$1" ;; esac; shift
done
[ ! -f "$FAKE/exit" ] || { printf 000; exit "$(cat "$FAKE/exit")"; }
[ ! -f "$FAKE/code" ] || { echo '{"error":"key SECRETKEY refused"}' > "$out"; cat "$FAKE/code"; exit 0; }
f="$FAKE/${url##*/}"
if [ -f "$f" ]; then jq -Rs '{body: ., served_at: "'"$(date +%s)$$"'"}' < "$f" > "$out"; printf 200; else echo '{}' > "$out"; printf 404; fi
EOF
chmod +x "$T/bin/curl"
export FAKE="$T/relay" PATH="$T/bin:$PATH"; : > "$FAKE/calls"
unset RELAY_URL RELAY_AUTH_FILE
has() { printf '%s' "$1" | grep -q -- "$2" && echo yes || echo no; }
calls() { wc -l < "$FAKE/calls" | tr -d ' '; }
expire() { find "$T/hub/.relay-cache" -type f -exec touch -t 202001010000 {} +; }   # the copies are no longer recent
echo "PROJECT_DIR=$T/w/rel" > "$T/projects/rel.env"; rnotes="$T/hub/projects/rel/HUB.md"
printf '## 현재\n- 베타\nrelay: space/rules\n- relay: `space/facts`, space/규칙\n' > "$rnotes"
echo '리뷰는 한국어로' > "$FAKE/space%2Frules"; echo 'API는 v2' > "$FAKE/space%2Ffacts"; echo '한글 문서' > "$FAKE/space%2F%EA%B7%9C%EC%B9%99"
go() { pre 'proj task rel "y"'; }

r="$(go)"
check "relay not configured: says so, no call" "yes yes 0" "$(has "$r" 'RELAY_URL or RELAY_AUTH_FILE is not set') $(has "$r" '베타') $(calls)"
check "relay not configured: does not block again" "[allow]" "$(ends "$(go)")"
check "relay not configured: old reminder" no "$(has "$(prompt)" Relay)"
rm -rf "$T/hub/.relay-cache" "$T/hub/.notes-state"
echo 'Authorization: Bearer SECRETKEY' > "$T/key"; printf 'RELAY_URL=https://relay.test/\nRELAY_AUTH_FILE=%s\n' "$T/key" > "$T/config"

r="$(go)"
check "relay documents are shown below HUB.md" "yes yes yes yes [deny]" "$(has "$r" '베타') $(has "$r" '리뷰는 한국어로') $(has "$r" 'API는 v2') $(has "$r" '한글 문서') $(ends "$r")"
check "the item address is encoded" yes "$(has "$(cat "$FAKE/calls")" 'https://relay.test/api/v1/items/space%2Frules$')"
check "the key goes to curl as a file" "yes no" "$(has "$(cat "$FAKE/calls")" "-H @$T/key") $(has "$(cat "$FAKE/calls")" SECRETKEY)"
n="$(calls)"
check "then passes without asking the server" "[allow] $n" "$(go) $(calls)"
expire
check "unchanged after a refresh: passes" "[allow] $((n + 3))" "$(go) $(calls)"
echo '리뷰는 영어로' > "$FAKE/space%2Frules"
check "a change waits while the copy is recent" "[allow]" "$(go)"
expire; r="$(go)"
check "a changed document is shown once" "yes [deny] [allow]" "$(has "$r" '리뷰는 영어로') $(ends "$r") $(go)"

expire; echo 28 > "$FAKE/exit"; n="$(calls)"
check "server down, seen copy: passes" "[allow]" "$(go)"
check "a failed server is not asked on every command" "[allow] $((n + 3))" "$(go) $(calls)"
jq -nc '{session_id: "s1"}' | "$N" forget "$T"; r="$(go)"
check "server down, new context: old copy with its time" "yes yes yes" "$(has "$r" 'OLD COPY received 20[0-9-]* [0-9:]*') $(has "$r" 'no answer within 3 seconds') $(has "$r" '리뷰는 영어로')"
rm -f "$FAKE/exit"; echo 401 > "$FAKE/code"; expire; jq -nc '{session_id: "s1"}' | "$N" forget "$T"; r="$(go)"
check "refused key: old copy, error answer not shown" "yes yes no" "$(has "$r" 'HTTP 401') $(has "$r" 'OLD COPY') $(has "$r" SECRETKEY)"
rm -f "$FAKE/code"; expire; go >/dev/null

mv "$FAKE/space%2Frules" "$FAKE/gone"; expire; r="$(go)"
check "404: says there is none, no old copy" "yes no [deny] [allow]" "$(has "$r" 'space/rules: there is no such document') $(has "$r" '리뷰는 영어로') $(ends "$r") $(go)"
echo 7 > "$FAKE/exit"; expire
r="$(go)"
check "404, then server down: a note, not a block" "yes [allow]" "$(has "$r" 'space/rules: could not be read') $(ends "$r")"
check "the note comes once" "[allow]" "$(go)"
rm -rf "$T/hub/.relay-cache"; jq -nc '{session_id: "s1"}' | "$N" forget "$T"; r="$(go)"
check "server down, no copy: HUB.md with a warning, then passes" "yes yes [deny] [allow]" "$(has "$r" '베타') $(has "$r" 'there is no copy') $(ends "$r") $(go)"
rm -f "$FAKE/exit"; mv "$FAKE/gone" "$FAKE/space%2Frules"; expire; r="$(go)"
check "server back: the documents are shown" "yes [deny]" "$(has "$r" '리뷰는 영어로') $(ends "$r")"

cp "$T/bin/curl" "$T/curl.ok"
sed -i.bak 's/{body: \., served_at/{item: {content: .}, served_at/' "$T/bin/curl"; expire
check "the text may sit one level down: same text, passes" "[allow]" "$(go)"
sed -i.bak 's/{content: \.}/{pending: {body: .}}/' "$T/bin/curl"; expire
jq -nc '{session_id: "s1"}' | "$N" forget "$T"; r="$(go)"
check "unknown answer: old copy, names the fields" "yes yes" "$(has "$r" 'OLD COPY') $(has "$r" 'its fields: item item.pending')"
cp "$T/curl.ok" "$T/bin/curl"; expire; go >/dev/null

n="$(calls)"; SID=s9 pre 'proj task smoke "y"' >/dev/null
check "a project without a relay line never asks the server" "$n" "$(calls)"
check "prompt: rules to Relay, state to HUB.md" "yes yes yes no" "$(r="$(prompt)"; echo "$(has "$r" 'POST /changes') $(has "$r" 'not saved') $(has "$r" 'HUB.md first') $(has "$r" SECRETKEY)")"
r="$(post 'proj task rel "y"')"
check "post: relay project is asked to propose" "yes yes" "$(has "$r" 'POST /changes') $(has "$r" 'approves')"
check "post: other projects as before" "yes no" "$(r="$(post 'proj task new "y"')"; echo "$(has "$r" 'Rewrite the line') $(has "$r" Relay)")"
# Stop: a lasting rule said without delegating or proposing is asked about once.
say() { jq -nc --arg p "$1" '{session_id: "s1", prompt: $p}' | "$N" prompt "$T" >/dev/null; }
stop() { jq -nc --argjson a "${1:-false}" '{session_id: "s1", stop_hook_active: $a}' | "$N" stop "$T"; }
say '앞으로 PR 제목은 영어로 써'; r="$(stop)"
check "stop: a lasting rule is asked about once" "block yes no []" "$(printf '%s' "$r" | jq -r .decision) $(has "$r" 'POST /changes') $(has "$r" SECRETKEY) [$(stop)]"
say '앞으로 이렇게 해'; check "stop: not while the hook goes on" "" "$(stop true)"
say '지금 상태 알려줘'; check "stop: other messages are left alone" "" "$(stop)"
say '항상 테스트해'; post 'proj task rel "y"' >/dev/null; check "stop: asked after delegating already" "" "$(stop)"
say '항상 테스트해'; post 'curl -sS -X POST https://relay.test/changes -d @f' >/dev/null; check "stop: proposed already" "" "$(stop)"
say '항상 테스트해'; echo >> "$T/hub/projects/rel/HUB.md"
check "post: HUB.md written in this turn, Relay is still asked" yes "$(has "$(post 'proj task rel "y"')" 'POST /changes')"
mv "$T/hub/projects/rel" "$T/rel.off"; say '항상 테스트해'; check "stop: no project uses Relay, silent" "" "$(stop)"; mv "$T/rel.off" "$T/hub/projects/rel"; go >/dev/null
echo 'if then (' > "$T/config"; expire
check "broken config does not block" "[allow]" "$(ends "$(go)")"
check "the key is in no file the hook wrote" "" "$(grep -rl SECRETKEY "$T/hub" || true)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
