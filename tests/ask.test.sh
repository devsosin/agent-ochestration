#!/bin/bash
# image/ask-gemini, image/ask-codex and `proj ask` against fake gemini / codex / docker (no network, no login).
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf "$t"' EXIT
export HOME="$t/home" ARGS="$t/args" STDIN="$t/stdin"
mkdir -p "$HOME/.gemini" "$HOME/.codex" "$t/bin" "$t/work"
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
has() { if grep -qF -- "$2" "$3"; then echo "ok   $1"; else echo "FAIL $1: '$2' not in $3"; fails=$((fails + 1)); fi; }
hasnt() { if grep -qF -- "$2" "$3"; then echo "FAIL $1: '$2' in $3"; fails=$((fails + 1)); else echo "ok   $1"; fi; }

# Fake CLIs record their arguments and stdin. FAKE_* steer them.
cat > "$t/bin/gemini" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > "$ARGS"; cat > "$STDIN"; env > "$ARGS.env"
echo "Loaded cached credentials." >&2
[ -z "${FAKE_SLEEP:-}" ] || sleep "$FAKE_SLEEP"
[ -z "${FAKE_NB:-}" ] || { mkdir -p nanobanana-output; printf 'NB' > nanobanana-output/gen.png; pwd > "$ARGS.cwd"; }
printf "%s" "${FAKE_OUT-- answer}"; exit "${FAKE_RC:-0}"
EOF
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
G="$root/image/ask-gemini" C="$root/image/ask-codex"
cd "$t/work"

# Gemini system settings check (stat faked: this also runs on macOS, whose stat differs from the container's).
mkdir -p "$t/sys"; echo '{}' > "$t/sys/settings.json"; export GEMINI_CLI_SYSTEM_SETTINGS_PATH="$t/sys/settings.json"
printf '#!/bin/sh\necho "${FAKE_STAT:-0 644}"\n' > "$t/bin/stat"; chmod +x "$t/bin/stat"
check "gemini refuses group-writable system settings" 5 "$(FAKE_STAT='0 664' "$G" hi 2>/dev/null; echo $?)"
check "gemini refuses system settings not owned by root" 5 "$(FAKE_STAT='501 644' "$G" hi 2>/dev/null; echo $?)"
check "gemini says why" "Gemini would skip" "$(FAKE_STAT='0 664' "$G" hi 2>&1 | grep -o 'Gemini would skip')"
check "secure system settings pass the check (then: no login)" 3 "$("$G" hi 2>/dev/null; echo $?)"
rm "$t/bin/stat"; export ASK_GEMINI_SKIP_SYSTEM_CHECK=1

# Not logged in: clear message, no run.
check "gemini without login exits 3" 3 "$("$G" hi 2>/dev/null; echo $?)"
check "codex without login exits 3"  3 "$("$C" hi 2>/dev/null; echo $?)"
echo '{}' > "$HOME/.gemini/oauth_creds.json"; echo '{}' > "$HOME/.codex/auth.json"

# ask-gemini: plan mode, policy, prompt on stdin, only the answer on stdout, tokens dropped.
out="$(GH_TOKEN=x CLAUDE_CODE_OAUTH_TOKEN=y "$G" "map the handlers" 2>"$t/err")"
check "gemini prints only the answer" "- answer" "$out"
has "gemini runs in plan mode" "plan" "$ARGS"
has "gemini loads the web policy" "/etc/agent-hub/gemini-policy.toml" "$ARGS"
has "gemini gets the prompt on stdin" "map the handlers" "$STDIN"
hasnt "gemini does not get GH_TOKEN" "GH_TOKEN=" "$ARGS.env"
hasnt "gemini does not get the Claude token" "CLAUDE_CODE_OAUTH_TOKEN=" "$ARGS.env"
check "gemini stderr noise hidden on success" "" "$(cat "$t/err")"
echo "from stdin" | "$G" - >/dev/null; has "gemini reads - from stdin" "from stdin" "$STDIN"
out="$(FAKE_OUT="$(head -c 300 /dev/zero | tr '\0' a)" "$G" --max-bytes 100 x)"
has "long answers are cut" "answer cut at 100 bytes" <(printf '%s' "$out")
check "gemini failure keeps the exit code" 5 "$(FAKE_RC=5 FAKE_OUT= "$G" x 2>/dev/null; echo $?)"
check "gemini timeout is 124" 124 "$(FAKE_SLEEP=5 "$G" --timeout 1 x 2>/dev/null; echo $?)"
check "gemini unknown option" 2 "$("$G" --yolo x 2>/dev/null; echo $?)"
AGENT_HUB_ALLOW_MERGE=1 "$G" x >/dev/null 2>&1
hasnt "gemini never gets the merge switch" "AGENT_HUB_ALLOW_MERGE=" "$ARGS.env"
has "gemini guard knows the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.env"
hasnt "gemini read run has no NanoBanana key" "NANOBANANA_API_KEY=" "$ARGS.env"

# ask-gemini --write: all tools, guard hook (image settings) decides; no commits.
echo "nb-key" > "$t/nb.key"; export ASK_NANOBANANA_KEY_FILE="$t/nb.key"
"$G" --write "save the research to docs/r.md" >/dev/null 2>&1
has "gemini --write is yolo" "yolo" "$ARGS"
hasnt "gemini --write is not plan" "plan" "$ARGS"
has "gemini --write forbids commits" "Do not commit" "$STDIN"
has "gemini --write gets the NanoBanana key" "NANOBANANA_API_KEY=nb-key" "$ARGS.env"

# ask-gemini --image: NanoBanana only, in a scratch folder; result moved to <out>.
echo img > r0.png
out="$(FAKE_NB=1 "$G" --image art/banner.png --ref r0.png "a travel banner" 2>/dev/null)"
check "gemini --image prints the path" "$t/work/art/banner.png" "$out"
check "gemini --image saved the file" NB "$(cat art/banner.png 2>/dev/null)"
has "gemini --image limits tools" "gemini-image-policy.toml" "$ARGS"
has "gemini --image allows only nanobanana" "nanobanana" "$ARGS"
has "gemini --image names the reference" "r0.png" "$STDIN"
check "gemini --image runs in a scratch folder" no "$([ "$(cat "$ARGS.cwd")" = "$t/work" ] && echo yes || echo no)"
check "gemini --image leaves no output folder" no "$([ -d nanobanana-output ] && echo yes || echo no)"
check "gemini --image does not overwrite" 2 "$(FAKE_NB=1 "$G" --image art/banner.png x 2>/dev/null; echo $?)"
check "gemini --image without a result fails" 1 "$("$G" --image art/b2.png x 2>/dev/null; echo $?)"
: > "$t/nb.key"
check "gemini --image without a key exits 3" 3 "$(FAKE_NB=1 "$G" --image art/b3.png x 2>/dev/null; echo $?)"

# ask-codex read-only / write.
out="$("$C" "why does the build fail" 2>/dev/null)"
check "codex prints the last message only" "codex answer" "$out"
has "codex read-only sandbox" "read-only" "$ARGS"
has "codex is ephemeral" "--ephemeral" "$ARGS"
has "codex prompt says do not modify" "Do not modify anything" "$STDIN"
AGENT_HUB_ALLOW_MERGE=1 GH_TOKEN=x "$C" --write "fix the parser" >/dev/null 2>&1
has "codex --write has full access (guard hook decides)" "danger-full-access" "$ARGS"
has "codex --write forbids commits" "Do not commit" "$STDIN"
hasnt "codex never gets the merge switch" "AGENT_HUB_ALLOW_MERGE=" "$ARGS.env"
hasnt "codex does not get GH_TOKEN" "GH_TOKEN=" "$ARGS.env"
has "codex guard knows the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.env"
check "codex read-only refuses without sandbox" 4 "$(FAKE_SANDBOX_RC=1 "$C" x 2>/dev/null; echo $?)"
check "codex --write needs no Codex sandbox" 0 "$(FAKE_SANDBOX_RC=1 "$C" --write x >/dev/null 2>&1; echo $?)"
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

# proj ask: argument checks and the docker exec it runs (docker faked).
export AGENT_HUB_HOME="$t/hub"; mkdir -p "$AGENT_HUB_HOME/projects" "$AGENT_HUB_HOME/accounts/acct"
printf 'PROJECT_NAME=demo\nPROJECT_DIR=%s\nACCOUNT=acct\nACCOUNT_DIR=%s\n' "$t/work" "$AGENT_HUB_HOME/accounts/acct" > "$AGENT_HUB_HOME/projects/demo.env"
cat > "$t/bin/docker" <<'EOF'
#!/bin/bash
case "$1" in
  inspect) echo true ;;
  exec) printf '%s\n' "$@" > "$ARGS.docker"; [ "$2" = -d ] || { cat > /dev/null; echo "the answer"; } ;;
esac
EOF
chmod +x "$t/bin/docker"
P="$root/bin/proj"
check "proj ask needs a tool" 1 "$("$P" ask demo claude x >/dev/null 2>&1; echo $?)"
check "proj ask without a Codex account says so" "has no codex account" "$("$P" ask demo codex x 2>&1 | grep -o 'has no codex account')"
mkdir -p "$AGENT_HUB_HOME/helpers/codex/c1" "$AGENT_HUB_HOME/helpers/gemini/g1"
printf 'codex=c1\ngemini=g1\n' > "$AGENT_HUB_HOME/accounts/acct/helpers"
check "proj ask with a logged-out Codex account says so" "is not logged in" "$("$P" ask demo codex x 2>&1 | grep -o 'is not logged in')"
echo '{}' > "$AGENT_HUB_HOME/helpers/codex/c1/auth.json"; echo '{}' > "$AGENT_HUB_HOME/helpers/gemini/g1/oauth_creds.json"
check "proj ask --image takes a file name" 1 "$("$P" ask demo codex --image ../a.png x >/dev/null 2>&1; echo $?)"
check "proj ask has no --write" 1 "$("$P" ask demo codex --write x >/dev/null 2>&1; echo $?)"
check "proj ask prints the answer" "the answer" "$("$P" ask demo gemini "trends" 2>/dev/null)"
has "proj ask runs the wrapper in the project dir" "ask-gemini" "$ARGS.docker"
has "proj ask works in the project dir" "$t/work" "$ARGS.docker"
"$P" ask demo codex --image hero.png "banner" >/dev/null 2>&1
has "proj ask --image saves into the ask folder" "/var/agent-hub/tasks/asks/" "$ARGS.docker"
has "proj ask tells the guard the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.docker"
"$P" ask demo gemini --image hero2.png "banner" >/dev/null 2>&1
has "proj ask --image works with gemini" "ask-gemini" "$ARGS.docker"
check "proj ask keeps prompt and answer" 3 "$(ls "$AGENT_HUB_HOME"/tasks/demo/asks/*/answer.md | wc -l | tr -d ' ')"
check "proj ask logs one line per call" 3 "$(wc -l < "$AGENT_HUB_HOME/ask.log" | tr -d ' ')"
check "asks do not show up as tasks" "" "$(ls "$AGENT_HUB_HOME"/tasks/demo/*/meta 2>/dev/null)"

# proj task --codex: same task record, Codex runs it through ask-codex --task.
check "codex task refuses --merge" "Claude only" "$("$P" task demo --codex --merge x 2>&1 | grep -o 'Claude only')"
"$P" task demo --codex "rename the helper" > "$t/task.out" 2>&1
td="$(ls -d "$AGENT_HUB_HOME"/tasks/demo/*/ | grep -v '/asks/$' | head -1)"; td="${td%/}"
has "codex task starts" "started (demo, codex)" "$t/task.out"
has "codex task is marked in meta" "AGENT=codex" "$td/meta"
has "codex task records the Codex account" "HELPER=c1" "$td/meta"
has "codex task runs ask-codex --task" "ask-codex --task" "$ARGS.docker"
has "codex task tells the guard the project folder" "AGENT_HUB_PROJECT_DIR=$t/work" "$ARGS.docker"
has "codex task prompt carries the rules" "Do not merge, push" "$td/codex-prompt.txt"
has "codex task prompt carries the task" "rename the helper" "$td/codex-prompt.txt"
printf '%s\n' '{"type":"thread.started","thread_id":"th-7"}' \
  '{"type":"item.completed","item":{"type":"command_execution","command":"bash -lc ls","exit_code":0}}' \
  '{"type":"item.completed","item":{"type":"agent_message","text":"renamed it"}}' \
  '{"type":"turn.completed","usage":{"input_tokens":100,"output_tokens":7}}' > "$td/log.jsonl"
echo "renamed it" > "$td/result.md"; echo 0 > "$td/exit"
check "codex task logs: shell step" "→ shell bash -lc ls (exit 0)" "$("$P" logs "$(basename "$td")" | head -1)"
check "codex task status shows the answer" "renamed it" "$("$P" status "$(basename "$td")" | tail -1)"
has "codex task status shows tokens" "100 tokens in / 7 out" <("$P" status "$(basename "$td")")
has "codex task transcript from its log" "renamed it" <("$P" transcript "$(basename "$td")" >/dev/null; cat "$td/transcript.md")
"$P" reply "$(basename "$td")" "also the docs" >/dev/null 2>&1
has "codex reply resumes the thread" "th-7" "$ARGS.docker"
check "codex reply sends only the new prompt" "also the docs" "$(cat "$td/codex-prompt.txt")"

# image/agent-usage: Codex app-server and Gemini quota API faked (no network).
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
printf '#!/bin/sh\necho list > "$ARGS.gemini-list"\n' > "$t/bin/gemini"; chmod +x "$t/bin/codex" "$t/bin/gemini"
echo '{}' > "$HOME/.codex/auth.json"; echo '{"access_token":"at-1"}' > "$HOME/.gemini/oauth_creds.json"
cat > "$t/quota.py" <<'EOF'
import json
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        ok = self.headers.get("Authorization") == "Bearer at-1"
        r = {}
        if self.path.endswith(":loadCodeAssist"):
            r = {"cloudaicompanionProject": "p-1", "currentTier": {"name": "Gemini Code Assist"}}
        elif self.path.endswith(":retrieveUserQuota") and body.get("project") == "p-1":
            r = {"buckets": [{"modelId": "gemini-2.5-pro", "remainingFraction": 0.75, "resetTime": "2096-01-01T00:00:00Z"},
                             {"modelId": "gemini-2.5-pro", "remainingFraction": 0.5, "tokenType": "TOKENS"},
                             {"modelId": "gemini-2.5-flash", "remainingFraction": 1}]}
        else:
            ok = False
        self.send_response(200 if ok else 401); self.end_headers(); self.wfile.write(json.dumps(r).encode())
s = HTTPServer(("127.0.0.1", 0), H); print(s.server_port, flush=True); s.serve_forever()
EOF
python3 -I "$t/quota.py" > "$t/port" & qpid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$t/port" ] && break; sleep 0.2; done
export AGENT_USAGE_GEMINI_API="http://127.0.0.1:$(cat "$t/port")/v1internal" NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
"$U" > "$t/usage" 2>/dev/null
cx="$(grep '"codex"' "$t/usage")"; gm="$(grep '"gemini"' "$t/usage")"
check "usage: codex plan"          plus "$(printf '%s' "$cx" | jq -r .plan)"
check "usage: codex windows"       "5h 0.12 7d 0.4" "$(printf '%s' "$cx" | jq -r '[.windows[] | "\(.name) \(.used)"] | join(" ")')"
check "usage: codex reset time"    4000000000 "$(printf '%s' "$cx" | jq -r '.windows[0].resets_at')"
check "usage: gemini refreshed login first" list "$(cat "$ARGS.gemini-list" 2>/dev/null)"
check "usage: gemini plan"         "Gemini Code Assist" "$(printf '%s' "$gm" | jq -r .plan)"
check "usage: gemini tighter bucket per model" "2.5-pro 0.5" "$(printf '%s' "$gm" | jq -r '.windows[0] | "\(.name) \(.used)"')"
check "usage: gemini models listed" 2 "$(printf '%s' "$gm" | jq '.windows | length')"
rm -f "$ARGS.gemini-list"
echo "{\"access_token\":\"at-1\",\"expiry_date\":$(( ($(date +%s) + 3600) * 1000 ))}" > "$HOME/.gemini/oauth_creds.json"
check "usage: valid token skips the slow Gemini CLI start" "2.5-pro 0.5" "$("$U" gemini 2>/dev/null | jq -r '.windows[0] | "\(.name) \(.used)"')"
check "usage: gemini CLI not started" no "$([ -f "$ARGS.gemini-list" ] && echo yes || echo no)"
echo '{"access_token":"wrong"}' > "$HOME/.gemini/oauth_creds.json"
check "usage: gemini auth error reported" "loadCodeAssist: HTTP 401" "$("$U" gemini 2>/dev/null | jq -r .error)"
rm "$HOME/.codex/auth.json"
check "usage: codex without login" "not logged in" "$("$U" codex 2>/dev/null | jq -r .error)"
kill "$qpid" 2>/dev/null

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
