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

# proj ask: argument checks and the docker exec it runs (docker faked).
export AGENT_HUB_HOME="$t/hub"; mkdir -p "$AGENT_HUB_HOME/projects"
printf 'PROJECT_DIR=%s\nACCOUNT_DIR=%s\n' "$t/work" "$t/acct" > "$AGENT_HUB_HOME/projects/demo.env"
cat > "$t/bin/docker" <<'EOF'
#!/bin/bash
case "$1" in inspect) echo true ;; exec) printf '%s\n' "$@" > "$ARGS.docker"; cat > /dev/null; echo "the answer" ;; esac
EOF
chmod +x "$t/bin/docker"
P="$root/bin/proj"
check "proj ask needs a tool" 1 "$("$P" ask demo claude x >/dev/null 2>&1; echo $?)"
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

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
