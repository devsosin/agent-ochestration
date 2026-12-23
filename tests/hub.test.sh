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

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
