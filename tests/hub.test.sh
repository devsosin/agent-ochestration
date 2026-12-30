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
input() { local none='{}'; jq -nc --arg s "${SID:-s1}" --arg c "$1" --argjson r "${2:-$none}" '{session_id: $s, tool_name: "Bash", tool_input: {command: $c}, tool_response: $r}'; }
pre() { input "$1" | "$N" pre "$T" 2>&1 && echo "[allow]" || echo "[deny]"; }
ends() { printf '%s\n' "$1" | tail -1; }
post() { input "$@" | "$N" post "$T" | jq -r '.hookSpecificOutput.additionalContext // empty'; }
prompt() { jq -nc '{session_id: "s1", prompt: "x"}' | "$N" prompt "$T"; }

long="$(printf 'proj task smoke --model opus - <<%sEOF%s\nDo it.\nproj task old is prose\nEOF' "'" "'")"
r="$(pre "$long")"
check "first task is held back" "[deny]" "$(ends "$r")"
check "the message carries the user's instructions" yes "$(printf '%s' "$r" | grep -q 'PR은 develop으로' && echo yes || echo no)"
check "the same command then goes through" "[allow]" "$(pre "$long")"
r="$(pre 'proj ask smoke codex "q"')"
check "first use of Codex in a chat: its guide, once" "yes [deny] [allow][allow]" "$(printf '%s' "$r" | grep -q 'guide: codex' && echo yes || echo no) $(ends "$r") $(pre 'proj ask smoke codex "q"')$(pre 'proj task new --codex "q"')"
check "the word codex in a prompt is no use of it" "[allow]" "$(SID=s8 pre 'proj task new "explain codex to me"')"
check "ask --dir and --codex show it too" "[deny][deny]" "$(ends "$(SID=s6 pre 'proj ask codex --dir /x - <<EOF')")$(ends "$(SID=s7 pre 'proj task new --model x --codex "q"')")"
check "reply of a seen project passes" "[allow]" "$(pre 'proj reply t1 "more"')"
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
# The chat's own edits of HUB.md are not shown back to it; what another chat changed is.
own() { # own <tool input without file_path>: a PostToolUse of Edit or Write; the test changes the file itself
  jq -nc --arg f "$notes" --argjson i "$1" '{session_id: "s1", tool_input: ($i + {file_path: $f}), tool_response: {}}' | "$N" post "$T"; }
printf -- '- 하나\n- 둘\n- 둘\n' > "$notes"; pre 'proj task smoke "y"' >/dev/null
printf -- '- 하나\n- 셋 $& \\n\n- 둘\n' > "$notes"; own '{"old_string": "- 둘\n- 둘", "new_string": "- 셋 $& \\n\n- 둘"}'
check "own Edit: not held back" "[allow]" "$(pre 'proj task smoke "y"')"
printf -- '- 하나\n- 넷\n- 남이 씀\n' > "$notes"; own '{"old_string": "- 셋 $& \\n\n- 둘", "new_string": "- 넷"}'; r="$(pre 'proj task smoke "y"')"
check "own Edit next to another chat's: only the other is shown" "yes no [deny]" "$(printf '%s' "$r" | grep -q '^+ - 남이 씀' && echo yes || echo no) $(printf '%s' "$r" | grep -q '넷' && echo yes || echo no) $(ends "$r")"
printf -- '- 새로\n- 씀\n' > "$notes"; own '{"content": "- 새로\n- 씀\n"}'
check "own Write: not held back" "[allow]" "$(pre 'proj task smoke "y"')"
check "another chat still sees it" "[deny]" "$(ends "$(SID=s3 pre 'proj task smoke "y"')")"
printf -- '- 다시\n- 다시\n' > "$notes"; own '{"content": "- 다시\n- 다시\n"}'
printf -- '- 끝\n- 끝\n' > "$notes"; own '{"old_string": "다시", "new_string": "끝", "replace_all": true}'
check "own Edit with replace_all: not held back" "[allow]" "$(pre 'proj task smoke "y"')"
jq -nc '{session_id: "s1"}' | "$N" forget "$T"; own '{"old_string": "x", "new_string": "끝"}'
check "own Edit before the file was shown (Edit needs a Read first): not held back" "[allow]" "$(pre 'proj task smoke "y"')"
# Edit as Claude Code reports it, with the file as it was: also when old_string is not found as given.
printf -- '- a\n- b\n- c\n- d\n' > "$notes"; own '{"content": "- a\n- b\n- c\n- d\n"}'
printf -- '- a\n- b\n- c\n- D\n' > "$notes"
jq -nc --arg f "$notes" '{session_id: "s1", tool_input: {file_path: $f, old_string: "“d”", new_string: "D"}, tool_response: {originalFile: "- a\n- b\n- c\n- d\n"}}' | "$N" post "$T"
check "own Edit, quotes changed by the tool: not held back" "[allow]" "$(pre 'proj task smoke "y"')"
# Own changes through the shell.
sh_edit() { pre "$1" >/dev/null; sh -c "$1"; post "$1" >/dev/null; }
sh_edit "sed -i.bak 's/^- a/- A/' '$notes'"; rm -f "$notes.bak"
check "own change through Bash: not held back" "[allow]" "$(pre 'proj task smoke "y"')"
printf -- '- A\n- b\n- c\n- theirs\n' > "$notes"; sh_edit "sed -i.bak 's/^- A/- mine/' '$notes'"; rm -f "$notes.bak"
r="$(pre 'proj task smoke "y"')"
check "own change through Bash next to another chat's: only the other is shown" "yes no [deny]" "$(printf '%s' "$r" | grep -q '^+ - theirs' && echo yes || echo no) $(printf '%s' "$r" | grep -q mine && echo yes || echo no) $(ends "$r")"
input "cat '$notes'" | "$N" pre "$T"; echo '- during' >> "$notes"; input 'proj ls' | "$N" pre "$T"
check "another chat's change is not taken for the own one of an earlier command" "[deny]" "$(ends "$(pre 'proj task smoke "y"')")"
head -c 5000 /dev/zero | tr '\0' x >> "$notes"
check "large file: compact it" yes "$(edit "$notes" | grep -q 'Compact it now' && echo yes || echo no)"
check "other files: silent" "" "$(edit /x/a.md)"

# Relay documents named in HUB.md. curl is a fake: no test reaches a server.
mkdir -p "$T/bin" "$T/relay" "$T/hub/projects/rel" "$T/projects"
cat > "$T/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE/calls"
out=""; url=""; q=""; ws=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift ;; --data-urlencode) case "$2" in q=*) q="${2#q=}" ;; workspace=*) ws="${2#*=}" ;; esac; shift ;; -m|-w|-H|--proto) shift ;; -*) ;; *) url="$1" ;; esac; shift
done
[ ! -f "$FAKE/exit" ] || { printf 000; exit "$(cat "$FAKE/exit")"; }
[ ! -f "$FAKE/code" ] || { echo '{"error":"key SECRETKEY refused"}' > "$out"; cat "$FAKE/code"; exit 0; }
case "$url" in */search)   # sections whose title or body has the word, other spaces included
  cat "$FAKE"/*%2F* | jq -s --arg q "$q" '{results: [.[] | .title as $t | .sections[] | select("\(.title) \(.body)" | contains($q)) | {ref, itemTitle: $t, title, excerpt: .body[:20]}][:5]}' > "$out"; printf 200; exit ;;
esac
case "$url" in */api/v1/guide) [ -f "$FAKE/server-guide" ] && { cat "$FAKE/server-guide" > "$out"; printf 200; exit; } ;; esac
f="$FAKE/${url##*/}"
if [ -f "$f" ]; then cat "$f" > "$out"; printf 200; else echo '{}' > "$out"; printf 404; fi
EOF
chmod +x "$T/bin/curl"
export FAKE="$T/relay" PATH="$T/bin:$PATH"; : > "$FAKE/calls"
unset RELAY_URL RELAY_AUTH_FILE
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }
calls() { grep -vc '/guide$' "$FAKE/calls" || true; }   # documents and searches, not the server's own guide
expire() { find "$T/hub/.relay-cache" -type f -exec touch -t 202001010000 {} +; }   # the copies are no longer recent
forget() { jq -nc '{session_id: "s1"}' | "$N" forget "$T"; }
doc() { # doc <space/document> <title> [<section> <title> <rev> <body>]...
  d="$1"; o="$(jq -nc --arg t "$2" '{title: $t, sections: []}')"; shift 2
  while [ $# -gt 0 ]; do o="$(printf '%s' "$o" | jq -c --arg r "$d#$1" --arg t "$2" --arg v "$3" --arg b "$4" '.sections += [{ref: $r, title: $t, rev: ($v | tonumber), body: $b}]')"; shift 4; done
  printf '%s' "$o" > "$FAKE/$(jq -rn --arg d "$d" '$d | @uri')"
}
echo "PROJECT_DIR=$T/w/rel" > "$T/projects/rel.env"; rnotes="$T/hub/projects/rel/HUB.md"
printf '## 현재\n- 베타\nrelay: space/rules\n- relay: `space/facts`, space/규칙\n' > "$rnotes"
doc space/rules 규칙 review 리뷰 1 '리뷰는 한국어로 한다' joint '합동 스킬' 1 '메테오는 셋이 쓴다'
doc space/facts 사실 api API 1 'API는 v2'; doc space/규칙 한글 a 가 1 '한글 문서'; doc other/x 남의것 m 메테오 1 '남의 공간'
go() { pre "proj task rel \"${1:-메테오를 고쳐줘}\""; }

r="$(go)"
check "relay not configured: says so, no call" "yes yes 0" "$(has "$r" 'RELAY_URL or RELAY_AUTH_FILE is not set') $(has "$r" '베타') $(calls)"
check "relay not configured: does not block again" "[allow]" "$(ends "$(go)")"
check "relay not configured: old reminder" no "$(has "$(prompt)" Relay)"
rm -rf "$T/hub/.relay-cache" "$T/hub/.notes-state"
echo 'Authorization: Bearer SECRETKEY' > "$T/key"; printf 'RELAY_URL=https://relay.test/\nRELAY_AUTH_FILE=%s\n' "$T/key" > "$T/config"

r="$(go)"
check "the first line says that nothing ran" yes "$(has "$(printf '%s\n' "$r" | head -1)" 'NOT RUN')"
check "sections only the first time, not when a line of HUB.md changed" "[deny] no" "$(go >/dev/null; echo '- 델타' >> "$rnotes"; o="$(go)"; sed -i.bak '/델타/d' "$rnotes"; rm "$rnotes.bak"; go >/dev/null; echo "$(ends "$o") $(has "$o" 'Found with')")"
check "one word in common of several is not enough" "no yes" "$(forget; o="$(go '메테오를 파란 하늘에')"; forget; q="$(go '메테오는 셋이 쓴다')"; echo "$(has "$o" 'Found with') $(has "$q" 'space/rules#joint')")"
check "names of the documents, not their text" "yes yes no no [deny]" "$(has "$r" '베타') $(has "$r" 'space/rules, space/facts, space/규칙') $(has "$r" '리뷰는 한국어로') $(has "$r" 'API는 v2') $(ends "$r")"
check "a section that fits the prompt, particle removed, other spaces left out" "yes yes no" "$(has "$r" '* space/rules#joint (규칙 > 합동 스킬)') $(has "$r" '메테오는 셋이 쓴다') $(has "$r" '남의 공간')"
check "the item address is encoded" yes "$(has "$(cat "$FAKE/calls")" 'https://relay.test/api/v1/items/space%2Frules')"
check "the key goes to curl as a file" "yes no" "$(has "$(cat "$FAKE/calls")" "-H @$T/key") $(has "$(cat "$FAKE/calls")" SECRETKEY)"
# The words come from the prompt, not from options and paths; a prompt in a file is read.
mkdir -p "$T/private/claude"; printf '메테오를 고쳐줘\n' > "$T/private/claude/world1.txt"
asked() { : > "$FAKE/calls"; forget; r="$(pre "$1")"; grep -oE ' q=[^ ]+' "$FAKE/calls" | sort -u | tr -d '\n' || true; }
sent="proj task rel --account tready --repo story --worktree --model fable - <"
check "prompt in a file: only its words are searched" " q=메테오" "$(asked "$sent $T/private/claude/world1.txt")"
check "quoted path, line break before it" " q=메테오" "$(asked "$sent \\
  \"$T/private/claude/world1.txt\"")"
check "heredoc: its words, no options" " q=메테오" "$(asked "$sent<'EOF'
메테오를 고쳐줘
EOF")"
check "missing file: nothing to search" "" "$(asked "$sent $T/private/claude/none.txt")"
mkdir -p "$T/accounts/a"; echo SECRETKEY > "$T/accounts/a/gh.token"
check "a secret of the hub is never searched for" "" "$(asked "$sent $T/accounts/a/gh.token")$(asked "$sent $T/key")"
n="$(calls)"
check "then passes without asking the server" "[allow] $n" "$(go) $(calls)"
expire
check "unchanged after a refresh: passes" "[allow] $((n + 3))" "$(go) $(calls)"
doc space/rules 규칙 review 리뷰 2 '리뷰는 영어로 한다' joint '합동 스킬' 1 '메테오는 셋이 쓴다'
check "a change waits while the copy is recent" "[allow]" "$(go)"
expire; r="$(go zzz)"
check "a changed section is shown once, nothing else of the document or HUB.md" "yes no no [deny] [allow]" "$(has "$r" '리뷰는 영어로') $(has "$r" 메테오는) $(has "$r" '베타') $(ends "$r") $(go zzz)"
forget; r="$(go zzz)"
check "another chat: not again" "no [deny]" "$(has "$r" '리뷰는 영어로') $(ends "$r")"
doc space/rules 규칙 review 리뷰 3 '리뷰는 짧게 한다'; forget; expire; r="$(go zzz)"
check "approved between two chats: shown, and what was removed" "yes yes" "$(has "$r" '리뷰는 짧게') $(has "$r" 'space/rules#joint was removed')"
echo '- 감마' >> "$rnotes"; r="$(go zzz)"
check "HUB.md: only the changed lines" "yes no" "$(has "$r" '+ - 감마') $(has "$r" '베타')"
check "no match for the prompt: no such part, then passes" "no [allow]" "$(has "$r" 'Found with') $(go zzz)"

expire; echo 28 > "$FAKE/exit"; n="$(calls)"
check "server down, seen copy: passes" "[allow]" "$(go)"
check "a failed server is not asked on every command" "[allow] $((n + 3))" "$(go) $(calls)"
forget; r="$(go)"
check "server down, new context: says the copy is old, does not search" "yes yes $((n + 3))" "$(has "$r" 'OLD COPY of: space/rules (20') $(has "$r" 'no answer within 3 seconds') $(calls)"
rm -f "$FAKE/exit"; echo 401 > "$FAKE/code"; expire; forget; r="$(go)"
check "refused key: old copy, error answer not shown" "yes yes no" "$(has "$r" 'HTTP 401') $(has "$r" 'OLD COPY') $(has "$r" SECRETKEY)"
rm -f "$FAKE/code"; expire; go >/dev/null

mv "$FAKE/space%2Frules" "$FAKE/gone"; expire; r="$(go zzz)"
check "404: says there is none, once" "yes [deny] [allow]" "$(has "$r" 'no such document (404): space/rules.') $(ends "$r") $(go zzz)"
echo 7 > "$FAKE/exit"; expire
r="$(go)"
check "404, then server down: a note, not a block" "yes [allow]" "$(has "$r" 'no copy: space/rules (no connection)') $(ends "$r")"
check "the note comes once" "[allow]" "$(go)"
rm -rf "$T/hub/.relay-cache"; forget; r="$(go)"
check "server down, no copy: HUB.md with a warning, then passes" "yes yes [deny] [allow]" "$(has "$r" '베타') $(has "$r" 'there is no copy') $(ends "$r") $(go)"
rm -f "$FAKE/exit"; mv "$FAKE/gone" "$FAKE/space%2Frules"; expire
check "server back: passes" "[allow]" "$(go)"

big="$(printf '메테오 가나다라 %.0s' $(seq 400))"
doc space/rules 규칙 a 가 9 "$big" b 나 9 "$big" c 다 9 "$big" d 라 9 "$big"; expire; r="$(go)"
size() { printf '%s' "$1" | sed '/^\[deny\]$/d' | jq -Rs length; }
check "large sections: under 3,000 characters, still in valid text" "yes yes" "$([ "$(size "$r")" -le 3000 ] && echo yes || size "$r") $(has "$r" 'Approved since')"
forget; r="$(go)"; hits="$(printf '%s' "$r" | sed -n '/^Found with/,/^(Whole/p' | jq -Rs length)"
check "three matching sections at most, about 2,000 characters" "3 yes" "$(printf '%s\n' "$r" | grep -c '^\* ') $([ "$hits" -le 2150 ] && echo yes || echo "$hits")"

cp "$T/bin/curl" "$T/curl.ok"
sed -i.bak 's/cat "\$f" > /jq "{item: {pending: .}}" "$f" > /' "$T/bin/curl"; expire; forget; r="$(go zzz)"
check "unknown answer: old copy, names the fields" "yes yes" "$(has "$r" 'OLD COPY') $(has "$r" 'its fields: item item.pending')"
cp "$T/curl.ok" "$T/bin/curl"; expire; go >/dev/null

# Documents of a second space (development next to the project's own) are treated like the first one's.
echo "PROJECT_DIR=$T/w/two" > "$T/projects/two.env"; mkdir -p "$T/hub/projects/two"; printf 'relay: space/facts\nrelay: development/rust\n' > "$T/hub/projects/two/HUB.md"
doc development/rust 러스트 err 오류 1 '크립톤은 thiserror로 한다' log 로그 1 'tracing을 쓴다'
two() { pre "proj task two \"$1\""; }
r="$(two '크립톤을 고쳐줘')"
check "second space: named, and its section that fits is found" "yes yes [deny]" "$(has "$r" 'Documents: space/facts, development/rust') $(has "$r" '* development/rust#err (러스트 > 오류)') $(ends "$r")"
doc development/rust 러스트 err 오류 2 '크립톤은 anyhow로 한다' log 로그 1 'tracing을 쓴다'; expire; r="$(two zzz)"
check "second space: an approved change is shown once" "yes no [deny] [allow]" "$(has "$r" 'anyhow로') $(has "$r" 'tracing을') $(ends "$r") $(two zzz)"
rm "$T/hub/projects/two/HUB.md" "$FAKE/development%2Frust"

n="$(calls)"; SID=s9 pre 'proj task smoke "y"' >/dev/null
check "a project without a relay line never asks the server" "$n" "$(calls)"
: > "$T/hub/.notes-state/s1/x"; rm -f "$T/hub/.notes-state/s1/relay.told"
check "prompt: rules to Relay, state to HUB.md" "yes yes yes no" "$(r="$(prompt)"; echo "$(has "$r" 'POST /changes') $(has "$r" 'not saved') $(has "$r" 'HUB.md first') $(has "$r" SECRETKEY)")"
r="$(post 'proj task rel "y"')"
check "post: relay project is asked to propose" "yes yes" "$(has "$r" 'POST /changes') $(has "$r" 'approves')"
check "post: other projects as before" "yes no" "$(r="$(post 'proj task new "y"')"; echo "$(has "$r" 'Rewrite the line') $(has "$r" Relay)")"
check "prompt: in full once per chat, then short" "no yes" "$(r="$(prompt)"; echo "$(has "$r" 'POST /changes') $(has "$r" 'as told before')")"
# The hub's own guide on Relay comes with the first command; the server's guide is kept as a copy.
echo 'POST /changes with JSON' > "$FAKE/server-guide"; expire; forget; r="$(go)"
check "relay guide: shown with the first command only" "yes no" "$(has "$r" 'guide: relay') $(expire; doc space/facts 사실 api API 7 'API는 v7'; has "$(go)" 'guide: relay')"
check "server's guide: kept" "POST /changes with JSON" "$(cat "$T/hub/.relay-cache/guide")"
sleep 1; prompt >/dev/null
check "reminders name the copy" yes "$(has "$(post 'proj task rel "y"')" "read how in $T/hub/.relay-cache/guide")"
check "server's guide unchanged: nothing said" "[allow]" "$(expire; go)"
echo 'POST /v2/changes' > "$FAKE/server-guide"; expire; r="$(go)"
check "server's guide changed: told once, without holding back" "yes [allow] [allow]" "$(has "$r" 'own guide changed') $(ends "$r") $(expire; go)"
echo 28 > "$FAKE/exit"; expire; go >/dev/null; rm "$FAKE/exit"
check "server down: the copy stays" "POST /v2/changes" "$(cat "$T/hub/.relay-cache/guide")"; expire; go >/dev/null
# Stop: a lasting rule said without delegating or proposing is asked about once.
say() { jq -nc --arg p "$1" '{session_id: "s1", prompt: $p}' | "$N" prompt "$T" >/dev/null; }
stop() { jq -nc --argjson a "${1:-false}" '{session_id: "s1", stop_hook_active: $a}' | "$N" stop "$T"; }
say '앞으로 PR 제목은 영어로 써'; r="$(stop)"
check "stop: a lasting rule is asked about once" "block yes no []" "$(printf '%s' "$r" | jq -r .decision) $(has "$r" 'POST /changes') $(has "$r" SECRETKEY) [$(stop)]"
say '앞으로 이렇게 해'; check "stop: not while the hook goes on" "" "$(stop true)"
say '지금 상태 알려줘'; check "stop: other messages are left alone" "" "$(stop)"
say '항상 테스트해'; post 'proj task rel "y"' >/dev/null; check "stop: asked after delegating already" "" "$(stop)"
say '항상 테스트해'; post 'curl -sS -X POST https://relay.test/changes -d @f' >/dev/null; check "stop: proposed already" "" "$(stop)"
sleep 1; say '항상 테스트해'; echo >> "$T/hub/projects/rel/HUB.md"   # bash 3.2 compares file times in whole seconds
check "post: HUB.md written in this turn, Relay is still asked" yes "$(has "$(post 'proj task rel "y"')" 'POST /changes')"
mv "$T/hub/projects/rel" "$T/rel.off"; say '항상 테스트해'; check "stop: no project uses Relay, silent" "" "$(stop)"; mv "$T/rel.off" "$T/hub/projects/rel"; go >/dev/null
echo 'if then (' > "$T/config"; expire
check "broken config does not block" "[allow]" "$(ends "$(go)")"
check "the key is in no file the hook wrote" "" "$(grep -rl SECRETKEY "$T/hub" || true)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
