#!/bin/bash
# image/ask-codex, image/agent-usage and `proj ask` against a fake codex / docker (no network, no login).
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
export HOME="$t/home" ARGS="$t/args" STDIN="$t/stdin"
mkdir -p "$HOME/.codex" "$t/bin" "$t/work"
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
has() { if grep -qF -- "$2" "$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' not in $3"; fails=$((fails + 1)); fi; }
hasnt() { if grep -qF -- "$2" "$3"; then echo "FAIL $1: '$2' in $3"; fails=$((fails + 1)); else echo "ok   $1"; fi; }

# The fake codex records its arguments and stdin. FAKE_* steer it.
cat > "$t/bin/codex" <<'EOF'
#!/bin/bash
if [ "$1" = sandbox ]; then exit "${FAKE_SANDBOX_RC:-0}"; fi
printf '%s\n' "$@" > "$ARGS"; cat > "$STDIN"; env > "$ARGS.env"
last=""; prev=""; for a in "$@"; do [ "$prev" = -o ] && last="$a"; prev="$a"; done
[ -z "$last" ] || printf '%s' "${FAKE_OUT:-codex answer}" > "$last"
if [ -n "${FAKE_IMAGE:-}" ]; then
  echo '{"type":"thread.started","thread_id":"th1"}'
  mkdir -p "$CODEX_HOME/generated_images/th1"; printf 'PNG' > "$CODEX_HOME/generated_images/th1/img.png"
fi
echo "progress noise" >&2; exit "${FAKE_RC:-0}"
EOF
chmod +x "$t/bin/"*
export PATH="$t/bin:$PATH"
C="$root/image/ask-codex"
cd "$t/work"

# Not logged in: clear message, no run.
check "codex without login exits 3"  3 "$("$C" hi 2>/dev/null; echo $?)"
echo '{}' > "$HOME/.codex/auth.json"

# ask-codex read-only / write.
out="$("$C" "why does the build fail" 2>/dev/null)"
check "codex prints the last message only" "codex answer" "$out"
has "codex read-only sandbox" "read-only" "$ARGS"
has "codex is ephemeral" "--ephemeral" "$ARGS"
has "codex prompt says do not modify" "Do not modify anything" "$STDIN"
out="$(FAKE_OUT="$(head -c 300 /dev/zero | tr '\0' a)" "$C" --max-bytes 100 x 2>/dev/null)"
has "long answers are cut" "answer cut at 100 bytes" <(printf '%s' "$out")
check "codex unknown option" 2 "$("$C" --yolo x 2>/dev/null; echo $?)"
AGENT_HUB_ALLOW_MERGE=1 GH_TOKEN=x "$C" --write "fix the parser" >/dev/null 2>&1
has "codex --write has full access (guard hook decides)" "danger-full-access" "$ARGS"
has "codex --write forbids commits" "Do not commit" "$STDIN"
hasnt "codex never gets the merge switch" "AGENT_HUB_ALLOW_MERGE=" "$ARGS.env"
hasnt "codex does not get GH_TOKEN" "GH_TOKEN=" "$ARGS.env"
has "codex guard knows the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.env"
check "codex read-only refuses without sandbox" 4 "$(FAKE_SANDBOX_RC=1 "$C" x 2>/dev/null; echo $?)"
check "codex --write needs no Codex sandbox" 0 "$(FAKE_SANDBOX_RC=1 "$C" --write x >/dev/null 2>&1; echo $?)"
check "codex --confined refuses a writable folder" 4 "$("$C" --confined x 2>/dev/null; echo $?)"
( cd /proc/self && FAKE_SANDBOX_RC=1 "$C" --confined x ) >/dev/null 2>&1   # a folder even root cannot write
has "codex --confined does not need Codex's sandbox" "danger-full-access" "$ARGS"
has "codex --confined has no web search" 'web_search="disabled"' "$ARGS"
has "codex --confined says do not modify" "Do not modify anything" "$STDIN"
check "codex --confined is read-only only" 2 "$("$C" --write --confined x 2>/dev/null; echo $?)"
check "codex --ref needs --image" 2 "$(echo x > r.png; "$C" --ref r.png x 2>/dev/null; echo $?)"

# ask-codex --image: moved from CODEX_HOME into the given path, never over an existing file.
out="$(FAKE_IMAGE=1 "$C" --image assets/hero.png --ref r.png "a hero banner" 2>/dev/null)"
check "codex --image prints the path" "assets/hero.png" "$out"
check "codex --image saved the file" PNG "$(cat assets/hero.png 2>/dev/null)"
has "codex --image passes the reference" "$t/work/r.png" "$ARGS"
has "codex --image turns the shell off" "shell_tool" "$ARGS"
check "codex --image cleans its thread folder" no "$([ -d "$HOME/.codex/generated_images/th1" ] && echo yes || echo no)"
check "codex --image does not overwrite" 2 "$(FAKE_IMAGE=1 "$C" --image assets/hero.png x 2>/dev/null; echo $?)"
check "codex --image needs an image name" 2 "$("$C" --image notes.txt x 2>/dev/null; echo $?)"
check "codex --image without a result fails" 1 "$("$C" --image b.png x 2>/dev/null; echo $?)"

# ask-codex --task (proj task --codex): the prompt as given, JSON events, thread kept, resumable.
echo "the task prompt" | "$C" --task --last "$t/last.md" - > "$t/events" 2>/dev/null
has "codex --task has full access" "danger-full-access" "$ARGS"
has "codex --task streams JSON events" "--json" "$ARGS"
hasnt "codex --task keeps the thread (not ephemeral)" "--ephemeral" "$ARGS"
hasnt "codex --task adds no helper preamble" "helper called by another agent" "$STDIN"
has "codex --task gets the prompt" "the task prompt" "$STDIN"
check "codex --task writes the last message" "codex answer" "$(cat "$t/last.md")"
echo "more" | "$C" --task --resume th-9 - >/dev/null 2>&1
check "codex --task --resume continues the thread" "resume th-9 -" "$(tail -3 "$ARGS" | tr '\n' ' ' | sed 's/ $//')"
check "codex --resume needs --task" 2 "$("$C" --resume th-9 x 2>/dev/null; echo $?)"

# Model and effort.
"$C" --model gpt-x --effort high x >/dev/null 2>&1
check "codex --model, --effort" "-m gpt-x -c model_reasoning_effort=\"high\"" "$(grep -A3 -x -- -m "$ARGS" | tr '\n' ' ' | sed 's/ $//')"
check "codex --effort takes a word" 2 "$("$C" --effort 'a"b' x 2>/dev/null; echo $?)"

# Relay's MCP server: only with a key and the address; the key is in the environment of codex, never in its arguments.
sed "s#/run/secrets/relay_token#$t/mcp_token#; s#/usr/local/lib/agent-hub/hooks/secrets#$t/bin/fake-secrets#" "$C" > "$t/bin/ask-codex-relay"
printf '#!/bin/bash\nsed s/ro-mcp-key-012345/[REDACTED]/g\n' > "$t/bin/fake-secrets"; chmod +x "$t/bin/"*
R="$t/bin/ask-codex-relay"; : > "$t/mcp_token"
RELAY_URL=https://relay.test "$R" x >/dev/null 2>&1; hasnt "codex: no MCP server without a key" mcp_servers "$ARGS"
printf ro-mcp-key-012345 > "$t/mcp_token"
"$R" x >/dev/null 2>&1; hasnt "codex: no MCP server without the address" mcp_servers "$ARGS"
export RELAY_URL=https://relay.test
for m in "" --write --task; do
  FAKE_OUT="key ro-mcp-key-012345" "$R" $m ${m:+--last "$t/last.md"} x > "$t/out" 2>/dev/null || "$R" $m x > "$t/out" 2>/dev/null
  has "codex ${m:-read}: MCP server relay" 'mcp_servers.relay.url="https://relay.test/mcp"' "$ARGS"
  hasnt "codex ${m:-read}: key not in the arguments" ro-mcp-key "$ARGS"
  has "codex ${m:-read}: key in codex's environment" AGENT_HUB_RELAY_TOKEN=ro-mcp-key "$ARGS.env"
  has "codex ${m:-read}: but not in its commands'" 'shell_environment_policy.exclude=["AGENT_HUB_RELAY_TOKEN"]' "$ARGS"
done
check "codex: MCP read tools only" "list_workspaces list_items search_items get_item list_manuals get_manual get_work" \
  "$(sed -n 's/^mcp_servers.relay.enabled_tools=//p' "$ARGS" | jq -r 'join(" ")')"
"$R" x >/dev/null 2>&1; has "codex: a helper is told about Relay" "MCP server relay" "$STDIN"
check "codex: key redacted in the answer" "key [REDACTED]" "$(FAKE_OUT="key ro-mcp-key-012345" "$R" x 2>/dev/null)"
FAKE_OUT="key ro-mcp-key-012345" "$R" --task --last "$t/last.md" x >/dev/null 2>&1
check "codex: key redacted in a task's result" "key [REDACTED]" "$(cat "$t/last.md")"
printf acct-key-0123456789 > "$HOME/.codex/relay.token"
"$R" --task x >/dev/null 2>&1
has "codex --task: the account's Relay key" AGENT_HUB_RELAY_TOKEN=acct-key "$ARGS.env"; hasnt "codex --task: that key not in the arguments" acct-key "$ARGS"
check "codex --task: may record work, not propose" "get_work start_work add_result" "$(sed -n 's/^mcp_servers.relay.enabled_tools=//p' "$ARGS" | jq -r '.[6:] | join(" ")')"
"$R" --write x >/dev/null 2>&1
has "codex helper runs keep the project's key" AGENT_HUB_RELAY_TOKEN=ro-mcp-key "$ARGS.env"; hasnt "codex helper runs: read tools only" start_work "$ARGS"
: > "$t/mcp_token"; "$R" --task x >/dev/null 2>&1; hasnt "codex --task: Relay off, no MCP server despite the account's key" mcp_servers "$ARGS"
printf ro-mcp-key-012345 > "$t/mcp_token"; rm "$HOME/.codex/relay.token"
FAKE_IMAGE=1 "$R" --image relay.png x >/dev/null 2>&1; hasnt "codex --image: no MCP server" mcp_servers "$ARGS"
unset RELAY_URL

# proj ask: argument checks and the docker exec it runs (docker faked).
export AGENT_HUB_HOME="$t/hub"; mkdir -p "$AGENT_HUB_HOME/projects" "$AGENT_HUB_HOME/accounts/acct"
printf 'PROJECT_NAME=demo\nPROJECT_DIR=%s\n' "$t/work" > "$AGENT_HUB_HOME/projects/demo.env"
cat > "$t/bin/docker" <<'EOF'
#!/bin/bash
case "$1" in
  inspect) echo true ;;
  run) case " $* " in *" ask-codex "*) ;; *) exit 1 ;; esac
    printf '%s\n' "$@" > "$ARGS.run"; cat > "$STDIN"; echo "the answer"; exit "${FAKE_RC:-0}" ;;
  exec) printf '%s\n' "$@" > "$ARGS.docker"; [ "$2" = -d ] || { cat > /dev/null; echo "the answer"; } ;;
esac
EOF
chmod +x "$t/bin/docker"
P="$root/bin/proj"
check "proj ask needs a tool" 1 "$("$P" ask demo claude x >/dev/null 2>&1; echo $?)"
check "proj ask without a Codex account says so" "no logged-in codex account" "$("$P" ask demo codex x 2>&1 | grep -o 'no logged-in codex account')"
mkdir -p "$AGENT_HUB_HOME/helpers/codex/c1"
check "proj ask with a logged-out Codex account says so" "is not logged in" "$("$P" ask demo codex --account c1 x 2>&1 | grep -o 'is not logged in')"
echo '{}' > "$AGENT_HUB_HOME/helpers/codex/c1/auth.json"
check "proj ask --image takes a file name" 1 "$("$P" ask demo codex --image ../a.png x >/dev/null 2>&1; echo $?)"
check "proj ask has no --write" 1 "$("$P" ask demo codex --write x >/dev/null 2>&1; echo $?)"
check "proj ask prints the answer" "the answer" "$("$P" ask demo codex "why" 2>/dev/null)"
has "proj ask runs the wrapper confined" "--confined" "$ARGS.run"
has "proj ask mounts the project read-only" "source=$t/work,target=$t/work,readonly" "$ARGS.run"
has "proj ask mounts the Codex login" "helpers/codex/c1:/home/node/.codex" "$ARGS.run"
hasnt "proj ask gives no account folder" "accounts/acct" "$ARGS.run"
hasnt "proj ask gives no Docker access" "docker.sock" "$ARGS.run"
check "proj ask sends the prompt" "why" "$(cat "$STDIN")"
check "proj ask with an old image names the fix" "proj build" "$(FAKE_RC=2 "$P" ask demo codex x 2>&1 | grep -o 'proj build')"
"$P" ask demo codex --image hero.png "banner" >/dev/null 2>&1
has "proj ask --image saves into the ask folder" "/var/agent-hub/tasks/asks/" "$ARGS.docker"
has "proj ask --image gives the container the Codex account" "CODEX_HOME=/var/agent-hub/codex/c1" "$ARGS.docker"
has "proj ask tells the guard the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.docker"
check "proj ask keeps prompt and answer" 3 "$(ls "$AGENT_HUB_HOME"/tasks/demo/asks/*/answer.md | wc -l | tr -d ' ')"
check "proj ask logs one line per call" 3 "$(wc -l < "$AGENT_HUB_HOME/ask.log" | tr -d ' ')"
check "asks do not show up as tasks" "" "$(ls "$AGENT_HUB_HOME"/tasks/demo/*/meta 2>/dev/null)"

hasnt "proj ask without Relay: no key" relay_token "$ARGS.run"
tok="$AGENT_HUB_HOME/projects/demo.relay.token"; printf ro-key-0123456789 > "$tok"
RELAY_URL=https://relay.test "$P" ask demo codex --model gpt-a --effort low "why" >/dev/null 2>&1
has "proj ask with Relay: key file, read-only" "type=bind,source=$tok,target=/run/secrets/relay_token,readonly" "$ARGS.run"
has "proj ask with Relay: address" "RELAY_URL=https://relay.test" "$ARGS.run"
hasnt "proj ask with Relay: key not in the arguments" ro-key "$ARGS.run"
has "proj ask --model, --effort" "--model gpt-a --effort low -" <(tr '\n' ' ' < "$ARGS.run")
: > "$tok"; "$P" model demo --codex gpt-d --effort medium >/dev/null
"$P" ask demo codex "why" >/dev/null 2>&1
has "proj ask: the project's defaults" "--model gpt-d --effort medium -" <(tr '\n' ' ' < "$ARGS.run")
hasnt "proj ask after Relay off: no key" relay_token "$ARGS.run"
"$P" ask demo codex --model gpt-a "why" >/dev/null 2>&1
has "proj ask: an option beats its default" "--model gpt-a --effort medium -" <(tr '\n' ' ' < "$ARGS.run")

# proj ask codex --dir: a folder that is no project, on any Codex account.
export WORKSPACE_ROOT="$t/ws"; mkdir -p "$t/ws/notes" "$t/other/x" "$HOME/.ssh"; ln -s "$t/other" "$t/ws/link"
real="$(cd "$t" && pwd -P)"
check "ask --dir answers" "the answer" "$("$P" ask codex --dir "$t/ws/notes" "what is here" 2>/dev/null)"
has "ask --dir mounts only that folder, read-only" "source=$real/ws/notes,target=$real/ws/notes,readonly" "$ARGS.run"
check "ask --dir is kept with the asks" 1 "$(ls "$AGENT_HUB_HOME"/tasks/_/asks/*/answer.md | wc -l | tr -d ' ')"
rm -f "$ARGS.run"
out() { "$P" ask codex --dir "$@" 2>&1 >/dev/null | grep -oE 'is outside|contains|settings folder|no folder|need a project|usage' | head -1; }
check "ask --dir: outside the workspace" "is outside" "$(out "$t/other/x" q)"
check "ask --dir: a symlink out of it" "is outside" "$(out "$t/ws/link/x" q)"
check "ask --dir: no such folder, no prompt" "no folder usage" "$(out "$t/ws/none" q) $(out "$t/ws/notes")"
check "ask --dir: no images" "need a project" "$(out "$t/ws/notes" --image a.png q)"
export ASK_DIRS="$t/other:$t"
check "ask --dir: folders with logins, even when allowed" "contains contains settings folder settings folder" \
  "$(out "$t" q) $(out "$HOME" q) $(out "$AGENT_HUB_HOME/accounts" q) $(out "$HOME/.ssh" q)"
check "ask --dir: refused ones start no container" no "$([ -e "$ARGS.run" ] && echo yes || echo no)"
check "ask --dir: ASK_DIRS allows more" "the answer" "$("$P" ask codex --dir "$t/other/x" q 2>/dev/null)"
unset ASK_DIRS WORKSPACE_ROOT

# proj task --codex: same task record, Codex runs it through ask-codex --task.
check "codex task refuses --merge" "Claude only" "$("$P" task demo --codex --merge x 2>&1 | grep -o 'Claude only')"
"$P" task demo --codex "rename the helper" > "$t/task.out" 2>&1
td="$(ls -d "$AGENT_HUB_HOME"/tasks/demo/*/ | grep -v '/asks/$' | head -1)"; td="${td%/}"
has "codex task starts" "started (demo, codex account c1)" "$t/task.out"
has "codex task is marked in meta" "AGENT=codex" "$td/meta"
has "codex task records the Codex account" "HELPER=c1" "$td/meta"
has "codex task runs ask-codex --task" "ask-codex --task" "$ARGS.docker"
has "codex task tells the guard the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.docker"
has "codex task prompt carries the rules" "Do not merge, push" "$td/codex-prompt.txt"
has "codex task prompt carries the task" "rename the helper" "$td/codex-prompt.txt"
has "codex task: the project's model and effort" "--model gpt-d --effort medium" <(tr '\n' ' ' < "$ARGS.docker")
hasnt "codex task without Relay is not told about it" "MCP server relay" "$td/codex-prompt.txt"
printf ro-key-0123456789 > "$tok"
for k in "" acct-key-0123456789; do
  printf '%s' "$k" > "$AGENT_HUB_HOME/helpers/codex/c1/relay.token"
  MAX_TASKS=9 "$P" task demo --codex "relay task" > "$t/task2.out" 2>&1; n="$(sed 's/ .*//' "$t/task2.out")"
  check "codex task: told to record work only with the account's key (${k:-none})" "$([ -n "$k" ] && echo 1 || echo 0)" "$(grep -c 'start_work and add_result' "$AGENT_HUB_HOME/tasks/demo/$n/codex-prompt.txt")"
  echo 0 > "$AGENT_HUB_HOME/tasks/demo/$n/exit"
done
rm "$AGENT_HUB_HOME/helpers/codex/c1/relay.token"; : > "$tok"
printf '%s\n' '{"type":"thread.started","thread_id":"th-7"}' \
  '{"type":"item.completed","item":{"type":"command_execution","command":"bash -lc ls","exit_code":0}}' \
  '{"type":"item.completed","item":{"type":"agent_message","text":"renamed it"}}' \
  '{"type":"turn.completed","usage":{"input_tokens":100,"output_tokens":7}}' > "$td/log.jsonl"
echo "renamed it" > "$td/result.md"; echo 0 > "$td/exit"
check "codex task logs: shell step" "→ shell bash -lc ls (exit 0)" "$("$P" logs "$(basename "$td")" | head -1)"
check "codex task status shows the answer" "renamed it" "$("$P" status "$(basename "$td")" | tail -1)"
has "codex task status shows tokens" "100 tokens in / 7 out" <("$P" status "$(basename "$td")")
has "codex task transcript from its log" "renamed it" <("$P" transcript "$(basename "$td")" >/dev/null; cat "$td/transcript.md")
has "codex task status: nothing recorded yet" "model    - " <("$P" status "$(basename "$td")")
ses="$AGENT_HUB_HOME/helpers/codex/c1/sessions/2027/01/01"; mkdir -p "$ses"
printf '%s\n' '{"type":"turn_context","payload":{"model":"gpt-old","effort":null}}' '{"type":"response_item","payload":{"text":"\"turn_context\""}}' \
  '{"type":"turn_context","payload":{"model":"gpt-ran","effort":"high"}}' > "$ses/rollout-2027-01-01T00-00-00-th-7.jsonl"
check "codex task status: model and effort that ran" "gpt-ran high" "$("$P" status "$(basename "$td")" | awk '$1 == "model" || $1 == "effort" { print $2 }' | tr '\n' ' ' | sed 's/ $//')"
"$P" reply "$(basename "$td")" "also the docs" >/dev/null 2>&1
has "codex reply resumes the thread" "th-7" "$ARGS.docker"
check "codex reply sends only the new prompt" "also the docs" "$(cat "$td/codex-prompt.txt")"

echo 0 > "$td/exit"; "$P" reply "$(basename "$td")" --model gpt-r --effort xhigh "more" >/dev/null 2>&1
has "codex reply --model, --effort" "--model gpt-r --effort xhigh --resume th-7" <(tr '\n' ' ' < "$ARGS.docker")
echo 0 > "$td/exit"; "$P" reply "$(basename "$td")" "and more" >/dev/null 2>&1
has "codex reply: they stay" "--model gpt-r --effort xhigh --resume th-7" <(tr '\n' ' ' < "$ARGS.docker")
mkdir -p "$AGENT_HUB_HOME/helpers/codex/c0"; echo '{}' > "$AGENT_HUB_HOME/helpers/codex/c0/auth.json"; echo 0 > "$td/exit"
"$P" reply "$(basename "$td")" "again" >/dev/null 2>&1
has "codex reply keeps the account that has the thread" "CODEX_HOME=/var/agent-hub/codex/c1" "$ARGS.docker"

# image/agent-usage: Codex app-server faked.
U="$root/image/agent-usage"
cat > "$t/bin/codex" <<'EOF'
#!/bin/bash
[ "$1" = app-server ] || exit 1
while IFS= read -r l; do
  case "$l" in
    *'"id":1'*) echo '{"id":1,"result":{}}' ;;
    *'"id":2'*) echo '{"method":"noise"}'; echo '{"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":4000000000},"secondary":{"usedPercent":40,"windowDurationMins":10080,"resetsAt":4000000001}}}}' ;;
  esac
done
EOF
chmod +x "$t/bin/codex"
echo '{}' > "$HOME/.codex/auth.json"
"$U" > "$t/usage" 2>/dev/null
cx="$(grep '"codex"' "$t/usage")"
check "usage: codex plan"          plus "$(printf '%s' "$cx" | jq -r .plan)"
check "usage: codex windows"       "5h 0.12 7d 0.4" "$(printf '%s' "$cx" | jq -r '[.windows[] | "\(.name) \(.used)"] | join(" ")')"
check "usage: codex reset time"    4000000000 "$(printf '%s' "$cx" | jq -r '.windows[0].resets_at')"
rm "$HOME/.codex/auth.json"
check "usage: codex without login" "not logged in" "$("$U" codex 2>/dev/null | jq -r .error)"

# image/relay against a fake curl (no server).
sed "s#/run/secrets/relay_token#$t/relay_token#" "$root/image/relay" > "$t/bin/relay"
cat > "$t/bin/curl" <<'EOF'
#!/bin/bash
cat > "$STDIN"; printf '%s\n' "$@" > "$ARGS"; printf '%s\n' "${FAKE_BODY-body}"; exit "${FAKE_RC:-0}"
EOF
chmod +x "$t/bin/relay" "$t/bin/curl"
check "relay: off without a key" 3 "$(RELAY_URL=https://relay.test relay >/dev/null 2>&1; echo $?)"
printf 'ro-key-0123456789' > "$t/relay_token"; export RELAY_URL=https://relay.test
r="$(relay)"; check "relay: search first, then the guide" "yes body https://relay.test/api/v1/guide" "$(case "$r" in ('Search first'*) echo yes ;; esac) $(echo "$r" | tail -1) $(tail -1 "$ARGS")"
check "relay: key only on stdin" "Authorization: Bearer ro-key-0123456789" "$(cat "$STDIN")"; hasnt "relay: key not in arguments" ro-key "$ARGS"
args() { tail -"$1" "$ARGS" | tr '\n' '|' | sed 's/|$//'; }
export FAKE_BODY='{"results":[{"ref":"living/skills#joint","itemTitle":"스킬","title":"합동","excerpt":"메테오는\n셋이","score":3}]}'
check "relay search: address, titles, excerpt" "living/skills#joint|  스킬 > 합동|  메테오는 셋이" "$(RELAY_SPACE=living relay search docs PR 결정 | tr '\n' '|' | sed 's/|$//')"
check "relay search: the project's space, 5 results" "--data-urlencode|q=docs PR 결정|--data-urlencode|workspace=living|--data-urlencode|limit=5|https://relay.test/api/v1/search" "$(args 7)"
check "relay search: no known space, all of them" "q=메테오|--data-urlencode|limit=5" "$(relay search 메테오 >/dev/null; args 4 | sed 's/|http.*//')"
check "relay search: nothing found is not an error" "0 yes" "$(r="$(FAKE_BODY='{"results":[]}' relay search 없는말)"; echo "$? $(case "$r" in (*'one short word'*) echo yes ;; esac)")"
check "relay search: an unknown answer is not printed" "1 " "$(r="$(FAKE_BODY='{"x":1}' relay search a 2>/dev/null)"; echo "$? $r")"
export FAKE_BODY='{"item":{"title":"스킬","sections":[{"ref":"living/skills#joint","title":"합동","body":"셋이"},{"ref":"living/skills#solo","title":"혼자","body":"하나"}]}}'
check "relay: document as text" "# 스킬||## 합동 [#joint]|셋이||## 혼자 [#solo]|하나 https://relay.test/api/v1/items/living%2Fskills" "$(relay living/skills | tr '\n' '|' | sed 's/|$//') $(tail -1 "$ARGS")"
check "relay: one section" "## 혼자 [#solo]|하나 https://relay.test/api/v1/items/living%2Fskills%23solo" "$(relay 'living/skills#solo' | tr '\n' '|' | sed 's/|$//') $(tail -1 "$ARGS")"
check "relay: a section answered alone" "## 혼자 [#solo]|하나" "$(FAKE_BODY='{"ref":"living/skills#solo","title":"혼자","body":"하나"}' relay 'living/skills#solo' | tr '\n' '|' | sed 's/|$//')"
check "relay: a section that is not there" 1 "$(relay 'living/skills#none' >/dev/null 2>&1; echo $?)"
check "relay: query values are encoded by curl, only GET" "--data-urlencode|q=기준 a&b|--data-urlencode|n=5|https://relay.test/api/v1/search" "$(relay /api/v1/search 'q=기준 a&b' n=5 >/dev/null; args 5)"
has "relay: sent as GET" -G "$ARGS"
check "relay: other addresses, a lone word" "64 64" "$(relay https://evil.test/x >/dev/null 2>&1; echo $?) $(relay 메테오 >/dev/null 2>&1; echo $?)"
check "relay: 404 points to search, no answer says to go on" "22 yes 28 yes" "$(r="$(FAKE_RC=22 relay a/b 2>&1 >/dev/null)"; echo "$? $(case "$r" in (*'relay search'*) echo yes ;; esac)") $(r="$(FAKE_RC=28 relay search a 2>&1 >/dev/null)"; echo "$? $(case "$r" in (*'go on without it'*) echo yes ;; esac)")"
unset FAKE_BODY

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
