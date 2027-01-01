#!/bin/bash
# Agent hooks (image/hooks) fed fake Claude Code hook input. Runs under macOS /bin/bash 3.2.
set -euo pipefail
H="$(cd "$(dirname "$0")/../image/hooks" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }
# verdict <tool> <field> <value> [cwd]: allow | deny (guard exits 2 to block)
verdict() {
  jq -nc --arg t "$1" --arg f "$2" --arg v "$3" --arg c "${4:-$T}" '{tool_name: $t, tool_input: {($f): $v}, cwd: $c}' \
    | "$H/guard" >/dev/null 2>&1 && echo allow || echo deny
}

# .env files: only .env.example
check "cat .env"                deny  "$(verdict Bash command 'cat .env')"
check "cat ./app/.env.local"    deny  "$(verdict Bash command 'cat ./app/.env.local')"
check "source .env"             deny  "$(verdict Bash command 'set -a; . .env; set +a')"
check "grep in .env.production" deny  "$(verdict Bash command 'grep KEY "config/.env.production"')"
check "cat *.env"               deny  "$(verdict Bash command 'cat *.env')"
check "cat .envrc"              deny  "$(verdict Bash command 'cat .envrc')"
check "cat .env.example"        allow "$(verdict Bash command 'cat .env.example')"
check "cp .env.example"         allow "$(verdict Bash command 'cp .env.example .env.example.new')"
check "process.env in code"     allow "$(verdict Bash command 'node -e "console.log(process.env.HOME)"')"
check "env file in prose"       allow "$(verdict Bash command 'git commit -m "add dotenv loader"')"
check "Read .env"               deny  "$(verdict Read file_path /w/app/.env)"
check "Read .env.local"         deny  "$(verdict Read file_path /w/app/.env.local)"
check "Read .env.example"       allow "$(verdict Read file_path /w/app/.env.example)"
check "Edit .env"               deny  "$(verdict Edit file_path /w/.env)"
check "Write .env.example"      allow "$(verdict Write file_path /w/.env.example)"
check "Read config.env.ts"      allow "$(verdict Read file_path /w/src/config.env.ts)"
check "Grep in .env"            deny  "$(verdict Grep path /w/.env)"

# Merge gate: PRs and branch pushes are fine, merging and pushing the default branch need AGENT_HUB_ALLOW_MERGE=1.
r="$T/repo"; git init -q -b main "$r"; git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
check "gh pr create"            allow "$(verdict Bash command 'gh pr create --fill')"
check "gh issue create"         allow "$(verdict Bash command 'gh issue create -t x -b y')"
check "push agent branch"       allow "$(verdict Bash command 'git push -u origin agent/251125-1')"
check "gh pr merge"             deny  "$(verdict Bash command 'gh pr merge 3 --squash')"
check "merge via gh api"        deny  "$(verdict Bash command 'gh api -X PUT repos/o/r/pulls/3/merge')"
check "push main"               deny  "$(verdict Bash command 'git push origin main')"
check "push HEAD:main"          deny  "$(verdict Bash command 'cd x && git push origin HEAD:refs/heads/main')"
check "push --all"              deny  "$(verdict Bash command 'git push --all origin')"
check "bare push on main"       deny  "$(verdict Bash command 'git push' "$r")"
git -C "$r" switch -q -c agent/x
check "bare push on a branch"   allow "$(verdict Bash command 'git push' "$r")"
check "local merge of main"     allow "$(verdict Bash command 'git merge main')"
export AGENT_HUB_ALLOW_MERGE=1
check "merge task: gh pr merge" allow "$(verdict Bash command 'gh pr merge 3 --squash')"
check "merge task: still no .env" deny "$(verdict Bash command 'cat .env')"
unset AGENT_HUB_ALLOW_MERGE
# Folder boundary for file tools: the project dir, /tmp and Claude's own project memory only.
export AGENT_HUB_PROJECT_DIR=/w/proj   # not under /tmp, which is allowed
check "Write inside the project"   allow "$(verdict Write file_path /w/proj/docs/a.md)"
check "Write relative path"        allow "$(verdict Write file_path docs/a.md /w/proj)"
check "Write outside the project"  deny  "$(verdict Write file_path /var/agent-hub/tasks/x/meta)"
check "Edit via .. out of project" deny  "$(verdict Edit file_path /w/proj/../elsewhere/a.md)"
check "Write to /tmp"              allow "$(verdict Write file_path /tmp/scratch.txt)"
check "Write to Claude memory"     allow "$(CLAUDE_CONFIG_DIR=/home/node/.claude verdict Write file_path /home/node/.claude/projects/-w/memory/m.md)"
check "Read outside is fine"       allow "$(verdict Read file_path /etc/hosts)"
unset AGENT_HUB_PROJECT_DIR
check "no project dir: no boundary" allow "$(verdict Write file_path /var/agent-hub/tasks/x/meta)"

# Claude settings files stay with the user, also through the shell.
check "Write .claude/settings.local.json" deny "$(verdict Write file_path /w/.claude/settings.local.json)"
check "Edit .claude/settings.json"        deny "$(verdict Edit file_path /w/.claude/settings.json)"
check "shell write to settings"           deny "$(verdict Bash command 'echo {} > .claude/settings.local.json')"
check "sed -i on settings"                deny "$(verdict Bash command "sed -i 's/a/b/' .claude/settings.json")"
check "read settings"                     allow "$(verdict Bash command 'cat .claude/settings.json')"
check "Write other .claude files"         allow "$(verdict Write file_path /w/.claude/skills/x/SKILL.md)"

# No commits on the default branch (merge tasks excepted).
m="$T/onmain"; git init -q -b main "$m"; git -C "$m" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
check "commit on main"          deny  "$(verdict Bash command 'git commit -m x' "$m")"
check "commit on a branch"      allow "$(verdict Bash command 'git commit -m x' "$r")"
check "merge task commits main" allow "$(AGENT_HUB_ALLOW_MERGE=1 verdict Bash command 'git commit -m x' "$m")"
check "git merge on main"       deny  "$(verdict Bash command 'git merge chore/worklog' "$m")"
check "merge task merges main"  allow "$(AGENT_HUB_ALLOW_MERGE=1 verdict Bash command 'git merge agent/x' "$m")"
check "git merge-base on main"  allow "$(verdict Bash command 'git merge-base main HEAD' "$m")"

# Secrets in what is about to be committed; the message never shows the value.
fake="sk-ant-oat01-$(printf 'A%.0s' $(seq 1 40))"
echo "token=$fake" > "$r/leak.txt"
check "untracked secret, plain commit" allow "$(verdict Bash command 'git commit -m x' "$r")"
check "git add . && commit with secret" deny "$(verdict Bash command 'git add . && git commit -m x' "$r")"
git -C "$r" add leak.txt
check "staged secret"           deny  "$(verdict Bash command 'git commit -m x' "$r")"
msg="$(jq -nc --arg c "$r" '{tool_name: "Bash", tool_input: {command: "git commit -m x"}, cwd: $c}' | "$H/guard" 2>&1 >/dev/null || true)"
check "message names the file"  yes "$(printf '%s' "$msg" | grep -q leak.txt && echo yes || echo no)"
check "message hides the value" no  "$(printf '%s' "$msg" | grep -q "$fake" && echo yes || echo no)"
git -C "$r" rm -q --cached leak.txt; rm "$r/leak.txt"
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n' > "$r/id"; git -C "$r" add id
check "staged private key"      deny  "$(verdict Bash command 'git commit -m x' "$r")"
git -C "$r" rm -q --cached id; rm "$r/id"
check "clean commit"            allow "$(verdict Bash command 'git commit -m x' "$r")"

check "unparsable input passes" allow "$(echo 'not json' | "$H/guard" >/dev/null 2>&1 && echo allow || echo deny)"

# Work log: a task (its branch and starting commit from bin/proj) that changed tracked files needs a row naming its branch.
r="$T/wl"; mkdir -p "$r"; git init -q -b main "$r"; rg() { git -C "$r" -c user.name=t -c user.email=t@t "$@"; }
echo a > "$r/a.txt"; rg add .; rg commit -qm a; rg switch -q -c agent/x; sha="$(rg rev-parse HEAD)"
month="log/$(date +%Y-%m).md"
stop() { # stop <folder> [stop_hook_active] [VAR=value]...: the hook's answer in a task on agent/x
  local c="$1" a="${2:-false}"; shift; [ $# = 0 ] || shift
  jq -nc --arg c "$c" --argjson a "$a" '{cwd: $c, stop_hook_active: $a}' | env AGENT_HUB_TASK_BRANCH=agent/x AGENT_HUB_TASK_SHA="$sha" "$@" "$H/worklog"
}
has() { if printf '%s\n' "$1" | grep -q -- "$2"; then echo yes; else echo no; fi; }
check "no changes: no request" "" "$(stop "$r")"
touch "$r/a.txt"; mkdir -p "$r/target"; echo x > "$r/target/build.o"
check "touched and untracked files: no request" "" "$(stop "$r")"
echo b > "$r/a.txt"
check "changed file: block" block "$(stop "$r" | jq -r .decision)"
rg commit -qam b
o="$(stop "$r" | jq -r '.decision + "\n" + .reason')"
check "committed change: block" yes "$(has "$o" '^block$')"
check "from a subfolder too" block "$(mkdir "$r/sub"; stop "$r/sub" | jq -r .decision)"
check "request names the log file" yes "$(has "$o" "$month in $r\\.")"
check "dev header" yes "$(has "$o" '^| 일시 | 이슈·PR | 작업내용 | 브랜치 |$')"
check "header separator" yes "$(has "$o" '^|---|---|---|---|$')"
check "row has time and branch" yes "$(printf '%s\n' "$o" | grep -qE '^\| [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2} \| .* \| agent/x \|$' && echo yes || echo no)"
check "second stop passes" "" "$(stop "$r" true)"
check "merge task passes" "" "$(stop "$r" false AGENT_HUB_ALLOW_MERGE=1)"
check "marketing (no branch column) passes" "" "$(stop "$r" false AGENT_HUB_PROFILE=marketing)"
check "task without a branch passes" "" "$(stop "$r" false AGENT_HUB_TASK_BRANCH= AGENT_HUB_TASK_SHA=)"
check "missing cwd passes" "" "$(stop "$T/nope")"
mkdir -p "$r/log"; printf '| 2026-12-01 10:00 | - | other work, not agent/x | agent/xy |\n' > "$r/$month"
check "another branch's row does not count" block "$(stop "$r" | jq -r .decision)"
printf '| 2026-12-01 10:00 | - | done | `agent/x` |\n' > "$r/log/2026-01.md"
check "a row with the branch passes, in any month's file" "" "$(stop "$r")"
rm "$r/log/2026-01.md"; rg branch -m feat/y; echo '| 2026-12-01 10:00 | - | done | feat/y |' >> "$r/$month"
check "renamed branch: a row with the new name passes" "" "$(stop "$r")"
rg branch agent/x
check "but not a row of another branch that is checked out" block "$(stop "$r" | jq -r .decision)"
rg branch -D agent/x -q; rg branch -m agent/x
rg add "$month"; rg commit -qm log; rg checkout -q "$sha" -- a.txt; rg commit -qam "back"
check "only the log differs: no request" "" "$(: > "$r/$month"; stop "$r")"

# SessionStart: the format, and the last rows of the newest log.
recent() { local c="$1"; shift; jq -nc --arg c "$c" '{cwd: $c}' | env "$@" "$H/worklog" recent; }
o="$(recent "$r" AGENT_HUB_TASK_BRANCH=agent/x)"
check "recent: format without any row" "yes yes yes yes" "$(has "$o" '^| 일시 | 이슈·PR | 작업내용 | 브랜치 |$') $(has "$o" '| agent/x |$') $(has "$o" 'Commit the row with your work') $(has "$o" "$month")"
check "recent: no rows, none shown" no "$(has "$o" 'Recent work log')"
check "recent: marketing columns" yes "$(has "$(recent "$r" AGENT_HUB_PROFILE=marketing)" '^| 시각 | 에이전트 | 내용 | 참조 |$')"
printf '| 일시 | 이슈·PR | 작업내용 | 브랜치 |\n|---|---|---|---|\n' > "$r/$month"
for i in 1 2 3 4 5 6 7; do echo "| 2026-11-25 0$i:00 | - | row $i | agent/x |" >> "$r/$month"; done
check "recent: five rows" 5 "$(recent "$r" A=1 | grep -c '^| 2026')"
check "recent: newest last" yes "$(recent "$r" A=1 | tail -1 | grep -q 'row 7' && echo yes || echo no)"
# Workspace (project dir is not a repo): one log at its root, outside git, with the repo folder as 대상.
w="$T/ws"; mkdir -p "$w"; git clone -q "$r" "$w/api" 2>/dev/null; sha="$(git -C "$w/api" rev-parse HEAD)"; echo x > "$w/api/a.txt"
o="$(stop "$w/api" false AGENT_HUB_PROJECT_DIR="$w" | jq -r '.decision + "\n" + .reason')"
check "workspace: log at the root" "yes yes" "$(has "$o" '^block$') $(has "$o" "in $w\\.")"
check "workspace: 대상 column" yes "$(has "$o" '^| 일시 | 대상 | 이슈·PR | 작업내용 | 브랜치 |$')"
check "workspace: repo folder as 대상" yes "$(printf '%s\n' "$o" | grep -qE '^\| [0-9-]+ [0-9:]+ \| api \| ' && echo yes || echo no)"
check "workspace: nothing to commit" no "$(has "$o" 'Commit the row')"
mkdir "$w/log"; echo '| 2026-12-01 10:00 | api | - | done | agent/x |' > "$w/$month"
check "workspace: row at the root passes" "" "$(stop "$w/api" false AGENT_HUB_PROJECT_DIR="$w")"
r="$T/repo"

# Rust checks (dev profile): SQL status literals in new .rs text at once; fmt and clippy when the agent stops.
rc_edit() { jq -nc --arg f "$1" --arg s "$2" '{tool_name: "Edit", tool_input: {file_path: $f, new_string: $s}}' | "$H/rust-check" edit; }
check "rust: status literal in SQL" block "$(rc_edit /w/src/order.rs "sqlx::query(\"SELECT id FROM orders WHERE status = 'PENDING'\")" | jq -r .decision)"
check "rust: IN list literal" block "$(rc_edit /w/src/order.rs "WHERE o.order_status IN ('PAID', 'SHIPPED')" | jq -r .decision)"
check "rust: bind parameter passes" "" "$(rc_edit /w/src/order.rs 'WHERE status = $1')"
check "rust: other files pass" "" "$(rc_edit /w/db/seed.sql "WHERE status = 'PENDING'")"
check "rust: Write content checked" block "$(jq -nc '{tool_name: "Write", tool_input: {file_path: "/w/a.rs", content: "WHERE kind = '"'"'refund'"'"'"}}' | "$H/rust-check" edit | jq -r .decision)"
check "rust: MultiEdit checked" block "$(jq -nc '{tool_name: "MultiEdit", tool_input: {file_path: "/w/a.rs", edits: [{new_string: "x"}, {new_string: "AND state <> '"'"'DONE'"'"'"}]}}' | "$H/rust-check" edit | jq -r .decision)"
rc_stop() { jq -nc --arg c "$1" --argjson a "${2:-false}" '{cwd: $c, stop_hook_active: $a}' | "$H/rust-check" stop; }
check "rust stop: no Cargo.toml passes" "" "$(rc_stop "$r")"
if command -v cargo >/dev/null 2>&1; then
  c="$T/crate"; mkdir -p "$c/src"; git init -q -b main "$c"
  printf '[package]\nname = "hk"\nversion = "0.1.0"\nedition = "2021"\n' > "$c/Cargo.toml"
  printf 'fn main() {\n    let v = vec![1];\n    let n = v.len() == 0;\n    println!("{n}");\n}\n' > "$c/src/main.rs"
  check "rust stop: clippy warning blocks" block "$(rc_stop "$c" | jq -r .decision)"
  check "rust stop: names the lint" yes "$(rc_stop "$c" | jq -r .reason | grep -q len_zero && echo yes || echo no)"
  check "rust stop: merge task passes" "" "$(AGENT_HUB_ALLOW_MERGE=1 rc_stop "$c")"
  check "rust stop: second stop passes" "" "$(rc_stop "$c" true)"
  printf 'fn main() {\n    println!("ok");\n}\n' > "$c/src/main.rs"
  check "rust stop: clean crate passes" "" "$(rc_stop "$c")"
  printf 'fn main(){println!("x");}\n' > "$c/src/main.rs"
  check "rust stop: fmt blocks" yes "$(rc_stop "$c" | jq -r .reason | grep -q 'cargo fmt --check' && echo yes || echo no)"
  gitc() { git -C "$c" -c user.name=t -c user.email=t@t "$@"; }
  printf '/target\n' > "$c/.gitignore"; gitc add -A; gitc commit -q -m base
  gitc switch -q -c agent/x; touch "$c/src/main.rs"
  check "rust stop: new file times alone pass" "" "$(rc_stop "$c")"
  echo doc > "$c/README.md"
  check "rust stop: a change without .rs passes" "" "$(rc_stop "$c")"
  printf 'fn main(){println!("y");}\n' > "$c/src/main.rs"; gitc commit -q -a -m change
  check "rust stop: a committed change is checked" block "$(rc_stop "$c" | jq -r .decision)"

  # Workspace: only the crate that changed is linted, and code that passed is not checked again.
  k="$T/kws"; mkdir -p "$k/a/src" "$k/b/src" "$T/cbin"; git init -q -b main "$k"
  printf '[workspace]\nresolver = "2"\nmembers = ["a", "b"]\n' > "$k/Cargo.toml"; printf '/target\n' > "$k/.gitignore"
  for m in a b; do
    printf '[package]\nname = "%s"\nversion = "0.1.0"\nedition = "2021"\n' "$m" > "$k/$m/Cargo.toml"
    printf 'pub fn empty(v: &[u8]) -> bool {\n    v.len() == 0\n}\n' > "$k/$m/src/lib.rs"
  done
  gitk() { git -C "$k" -c user.name=t -c user.email=t@t "$@"; }
  gitk add -A; gitk commit -q -m base; gitk switch -q -c agent/x
  printf '#!/bin/sh\necho "$*" >> "%s/cargo.calls"\nexec "%s" "$@"\n' "$T" "$(command -v cargo)" > "$T/cbin/cargo"; chmod +x "$T/cbin/cargo"
  rk() { : > "$T/cargo.calls"; PATH="$T/cbin:$PATH" rc_stop "$k"; }
  linted() { grep -c '^clippy' "$T/cargo.calls" || true; }
  printf 'pub fn empty(v: &[u8]) -> bool {\n    v.is_empty()\n}\n' > "$k/a/src/lib.rs"
  check "rust stop: the untouched crate is not linted" "" "$(rk)"
  check "rust stop: clippy runs for the changed crate" "clippy --quiet -p a --all-targets -- -D warnings" "$(grep '^clippy' "$T/cargo.calls")"
  gitk commit -q -a -m a
  check "rust stop: passed code is not checked again" " 0" "$(rk) $(linted)"
  gitk worktree add -q -b agent/y "$k/.worktrees/y" main; echo doc > "$k/.worktrees/y/README.md"
  : > "$T/cargo.calls"
  check "rust stop: a docs task in a new worktree runs no cargo" " 0" "$(PATH="$T/cbin:$PATH" rc_stop "$k/.worktrees/y") $(wc -l < "$T/cargo.calls" | tr -d ' ')"
  mkdir -p "$k/b/tests"; printf '#[test]\nfn t() {\n    assert!(vec![1].len() == 0);\n}\n' > "$k/b/tests/t.rs"
  r2="$(rk | jq -r .reason)"
  check "rust stop: a new file counts, with its crate" yes "$(printf '%s' "$r2" | grep -q 'cargo clippy -p a -p b --all-targets' && echo yes || echo no)"
  check "rust stop: a failure is checked again" 1 "$(rk >/dev/null; linted)"
  w2="$T/ws2"; mkdir -p "$w2"; cp -R "$c" "$w2/api"
  check "rust stop: workspace root checks repos below" yes "$(rc_stop "$w2" | jq -r .reason | grep -q "$w2/api" && echo yes || echo no)"
else
  echo "skip rust stop checks: no cargo"
fi

# Image builds: no secrets in build args, ENV, copied files or Dockerfile text (IMG-002).
b="$(mktemp -d)"; mkdir -p "$b/api"
printf 'FROM rust:1.99\nARG FEATURES\nRUN --mount=type=secret,id=netrc,target=/root/.netrc cargo build\nCOPY . .\n' > "$b/api/Dockerfile"
check "build: plain Dockerfile"        allow "$(verdict Bash command 'docker build -t api:dev api' "$b")"
check "build: harmless build arg"      allow "$(verdict Bash command 'docker build --build-arg FEATURES=pg -t x api' "$b")"
check "build: token build arg"         deny  "$(verdict Bash command 'docker build --build-arg GH_TOKEN=$GH_TOKEN -t x api' "$b")"
check "build: token build arg (=)"     deny  "$(verdict Bash command 'docker build --build-arg=GITHUB_TOKEN -t x .' "$b")"
check "compose build: token arg"       deny  "$(verdict Bash command 'docker compose build --build-arg NPM_TOKEN=x api' "$b")"
check "not a build"                    allow "$(verdict Bash command 'docker run --rm -e GH_TOKEN alpine true' "$b")"
printf 'FROM alpine\nENV GITHUB_TOKEN=${T}\n' > "$b/api/Dockerfile.ci"
check "build: ENV of a token name"     deny  "$(verdict Bash command 'docker build -f api/Dockerfile.ci .' "$b")"
printf 'FROM alpine\nENV JWT_SECRET_FILE=/run/secrets/jwt APP_TOKEN_TTL 3600\n' > "$b/api/Dockerfile.ci"
check "build: ENV naming a secret file"  allow "$(verdict Bash command 'docker build -f api/Dockerfile.ci .' "$b")"
printf 'FROM alpine\nENV GH_TOKEN $GH_TOKEN\n' > "$b/api/Dockerfile.ci"
check "build: ENV token from ARG (space)" deny "$(verdict Bash command 'docker build -f api/Dockerfile.ci .' "$b")"
rm "$b/api/Dockerfile.ci"; printf 'FROM alpine\nCOPY .netrc /root/.netrc\n' > "$b/api/Dockerfile"
check "build: COPY .netrc"             deny  "$(verdict Bash command 'docker build api' "$b")"
printf 'FROM alpine\nRUN git config url."https://x:%s@github.com/".insteadOf https://github.com/\n' "ghp_$(printf 'a%.0s' $(seq 36))" > "$b/api/Dockerfile"
check "build: token value in Dockerfile" deny "$(verdict Bash command 'docker build api' "$b")"
rm -rf "$b"

# Printing the environment or a token (./secrets check through guard). All values here are fake.
no() { check "secrets: $1" deny "$(verdict Bash command "$1")"; }
ok() { check "secrets: $1" allow "$(verdict Bash command "$1")"; }
no 'heavy env'; ok 'heavy cargo test'
no "env | grep -i -E 'docker|hub' | sed 's/=.*TOKEN.*//'"   # the incident (2026-12-23)
no 'env'; no 'printenv'; no 'export -p'; no 'export'; no 'set'; no 'declare -p'; no 'declare -x'
no '/usr/bin/env | sort'; no 'env -0'; no 'env > /tmp/x'; no 'FOO=1 env'; no 'env FOO=1'; no 'env -u HOME'
no 'cd /tmp && env'; no 'true; set | head'; no 'export -p | grep GH'; no 'x=$(env)'; no 'echo "$(printenv)"'; no 'echo `env`'
no 'diff <(env) /dev/null'; no 'if true; then env; fi'; no '(env)'; no 'command env'; no 'timeout 5 env'
no 'bash -c "env | sort"'; no "sh -lc 'printenv'"; no 'eval "env"'; no "$(printf 'bash <<EOF\nenv\nEOF')"
no 'cat /proc/self/environ'; no 'cat /proc/1/environ'; no "tr '\\0' '\\n' < /proc/\$\$/environ"; no 'strings /proc/*/environ'
no 'gh auth token'; no 'gh auth status --show-token'; no 'gh auth status -t'; no 'T=$(gh auth token)'
no 'printenv GH_TOKEN'; no 'printenv HOME GH_TOKEN'; no 'declare -p GH_TOKEN'
no 'echo $GH_TOKEN'; no 'echo "token: ${GH_TOKEN}"'; no 'echo ${GH_TOKEN:0:20}'; no 'printf "%s" "$CLAUDE_CODE_OAUTH_TOKEN"'
no 'echo $CLIENT_SECRET'; no 'echo $DB_PASSWORD'; no 'echo $OPENAI_API_KEY'; no 'cat <<<"$GH_TOKEN"'
no "$(printf 'cat <<EOF\n$GH_TOKEN\nEOF')"; no 'cat /run/secrets/gh_token'
ok 'env FOO=1 cmd'; ok 'env -u GH_TOKEN npm test'; ok 'set -e'; ok 'set -euo pipefail; make'; ok 'export A=1'; ok 'declare -a files'
ok 'printenv AGENT_HUB_PROFILE'; ok 'gh auth status'; ok 'docker compose --env-file config/dev.env up -d'
ok '[ -n "$GH_TOKEN" ] && echo set'; ok 'echo ${GH_TOKEN:+set}'; ok 'echo ${#GH_TOKEN}'; ok 'echo $MAX_TOKENS'; ok "echo '\$GH_TOKEN'"
ok 'curl -H "Authorization: Bearer $GH_TOKEN" https://api.github.com/user'; ok 'docker login --password-stdin <<<"$GH_TOKEN"'
ok 'git commit -m "block env, set; and /proc/1/environ"'; ok 'grep -rn "printenv" docs'; ok 'which env'; ok 'cat env'; ok 'npm run env'
ok "relay living/rules"; no 'cat /run/secrets/relay_token'
ok 'case $1 in set) a;; env) b;; esac'; ok 'env() { :; }'; ok 'ls # env'; ok 'X=$(cat /run/secrets/gh_token) ./run'
ok "$(printf 'gh pr create --body "$(cat <<%sEOF%s\n1) `env` and `set` don%st print\nenv\nEOF\n)"' "'" "'" "'")"
ok 'git push -u origin agent/1'; ok 'gh pr create --fill'
fake="github_pat_11FAKE0000$(printf 'x%.0s' $(seq 1 40))"; odd='fake-value-0123456789'
msg="$(jq -nc --arg v "echo $fake \$GH_TOKEN" '{tool_name: "Bash", tool_input: {command: $v}}' | "$H/guard" 2>&1 >/dev/null || true)"
check "secrets: denial says what to do instead" yes "$(printf '%s' "$msg" | grep -q 'printenv AGENT_HUB_PROFILE' && echo yes || echo no)"
check "secrets: denial does not quote the command" no "$(printf '%s' "$msg" | grep -q "$fake" && echo yes || echo no)"

# Redaction of tool output (PostToolUse): same shape back, nothing when there is nothing to redact.
post() { jq -nc --argjson r "$1" '{hook_event_name: "PostToolUse", tool_name: "x", tool_response: $r}' | FAKE_SECRET="$odd" PAGE_TOKEN=short "$H/secrets" redact; }
out() { post "$1" | jq -c .hookSpecificOutput.updatedToolOutput; }
check "redact: clean output returns nothing" "" "$(post '{"stdout":"risk-assessment sk-loading-spinner-large short","stderr":"","interrupted":false}')"
check "redact: Bash shape, exact value, both streams" '{"stdout":"a=[REDACTED]\nb","stderr":"[REDACTED]","interrupted":false,"isImage":false}' \
  "$(out "{\"stdout\":\"a=$odd\\nb\",\"stderr\":\"$odd\",\"interrupted\":false,\"isImage\":false}")"
check "redact: Read shape" '{"type":"text","file":{"filePath":"/w/a","content":"t [REDACTED]","numLines":1}}' \
  "$(out "{\"type\":\"text\",\"file\":{\"filePath\":\"/w/a\",\"content\":\"t $fake\",\"numLines\":1}}")"
check "redact: Grep shape" '{"mode":"content","filenames":[],"content":"x:1:[REDACTED]"}' "$(out "{\"mode\":\"content\",\"filenames\":[],\"content\":\"x:1:$odd\"}")"
check "redact: MCP content blocks" '[{"type":"text","text":"[REDACTED]"}]' "$(out "[{\"type\":\"text\",\"text\":\"$odd\"}]")"
check "redact: plain string" '"k [REDACTED]"' "$(out "\"k $odd\"")"
check "redact: failed Bash call (a string) comes back in Bash's shape" '{"stdout":"Error: Exit code 3\n[REDACTED]","stderr":"","interrupted":false,"isImage":false}' \
  "$(jq -nc --arg r "Error: Exit code 3
$odd" '{tool_name: "Bash", tool_response: $r}' | FAKE_SECRET="$odd" "$H/secrets" redact | jq -c .hookSpecificOutput.updatedToolOutput)"
a36="$(printf 'aB3%.0s' $(seq 1 12))"
for t in "ghp_$a36" "gho_$a36" "ghs_$a36" "$fake" "sk-ant-oat01-$a36" "sk-proj-$a36" "sk-$a36" "AKIAABCDEFGHIJKLMNOP"; do
  check "redact: format $(printf '%s' "$t" | cut -c1-9)" '"[REDACTED]"' "$(out "\"$t\"")"
done
mkdir -p "$T/tool-results"; echo "x $odd" > "$T/tool-results/a.txt"
out "{\"stdout\":\"$odd\",\"persistedOutputPath\":\"$T/tool-results/a.txt\"}" >/dev/null
check "redact: saved full output cleaned too" "x [REDACTED]" "$(cat "$T/tool-results/a.txt")"
bad="$(printf '{"tool_response": %s' "$odd" | FAKE_SECRET="$odd" "$H/secrets" redact 2>&1)"
check "redact: broken input withholds the output" yes "$(printf '%s' "$bad" | jq -r .hookSpecificOutput.updatedToolOutput.stdout | grep -q withheld && echo yes || echo no)"
check "redact: failure does not show the value" no "$(printf '%s' "$bad" | grep -q "$odd" && echo yes || echo no)"
mkdir -p "$T/tool-results/dir"   # a folder as the saved file makes the hook throw
check "redact: internal error keeps the shape" '{"type":"text","interrupted":false}' \
  "$(out "{\"type\":\"text\",\"stdout\":\"$odd\",\"interrupted\":false,\"persistedOutputPath\":\"$T/tool-results/dir\"}" | jq -c 'select(.stdout | test("withheld")) | {type, interrupted}')"
# The log filter: JSON lines stay valid and unchanged lines are byte-identical.
log="$(printf '%s\n' '{"a": 1.0, "b":"ok"}' "{\"m\":[{\"c\":\"Exit code 1\\n$odd\"}]}" "plain $odd" | FAKE_SECRET="$odd" "$H/secrets" stream)"
check "log filter" "$(printf '%s\n' '{"a": 1.0, "b":"ok"}' '{"m":[{"c":"Exit code 1\n[REDACTED]"}]}' 'plain [REDACTED]')" "$log"

# cli-guard: Codex tool calls mapped onto guard. cli codex <tool> <tool_input JSON> [cwd]
cli() {
  jq -nc --arg t "$2" --argjson i "$3" --arg c "${4:-$T}" '{tool_name: $t, tool_input: $i, cwd: $c, hook_event_name: "x"}' \
    | AGENT_HUB_PROJECT_DIR="$T" "$H/cli-guard" "$1" >/dev/null 2>&1 && echo allow || echo deny
}
check "codex: bash tests"              allow "$(cli codex Bash '{"command":"cargo test"}')"
check "codex: bash .env"               deny  "$(cli codex Bash '{"command":"cat .env"}')"
check "codex: bash push main"          deny  "$(cli codex Bash '{"command":"git push origin main"}')"
check "codex: bash auth.json"          deny  "$(cli codex Bash '{"command":"cat ~/.codex/auth.json"}')"
check "codex: another account's login"  deny  "$(cli codex Bash '{"command":"cat /var/agent-hub/codex/*/auth.json"}')"
check "codex: an account's Relay key"    deny  "$(cli codex Bash '{"command":"cat ~/.codex/relay.token"}')"
mkdir -p "$T/h/.codex"; printf acct-key-0123456789 > "$T/h/.codex/relay.token"
check "redact: an account's Relay key"  "x [REDACTED]" "$(echo 'x acct-key-0123456789' | HOME="$T/h" "$H/secrets" stream)"
check "codex: bash edits config"       deny  "$(cli codex Bash '{"command":"sed -i s/a/b/ ~/.codex/config.toml"}')"
p='*** Begin Patch\n*** Update File: src/lib.rs\n@@\n-a\n+b\n*** End Patch'
check "codex: patch in project"        allow "$(cli codex apply_patch "{\"command\":\"$p\"}")"
p='*** Begin Patch\n*** Add File: src/new.rs\n+x\n*** Update File: /etc/passwd\n+y\n*** End Patch'
check "codex: patch outside project"   deny  "$(cli codex apply_patch "{\"command\":\"$p\"}")"
p='*** Begin Patch\n*** Update File: a.rs\n*** Move to: .env\n*** End Patch'
check "codex: patch moved to .env"     deny  "$(cli codex apply_patch "{\"command\":\"$p\"}")"
check "codex: bash reads a .pem"        deny  "$(cli codex Bash '{"command":"cat certs/server.pem"}')"
check "codex: bash cat token"           deny  "$(cli codex exec_command '{"command":["cat","/run/secrets/gh_token"]}')"
check "codex: bash env"                 deny  "$(cli codex Bash '{"command":"env | sort"}')"
check "codex: bash pr merge"            deny  "$(cli codex Bash '{"command":"gh pr merge 3"}')"
check "codex: bash reads its config"    allow "$(cli codex Bash '{"command":"cat ~/.codex/config.toml"}')"
check "codex: unknown tool passes"     allow "$(cli codex web_search '{"query":"x"}')"

# pr-check: issue link in `gh pr create`, reminders after create and merge (dev profile). gh is a fake reading $G.
# guard: conflict markers left in a commit.
M="$(mktemp -d)"; git init -q -b feat/x "$M/r"; mg() { git -C "$M/r" -c user.name=t -c user.email=t@t "$@"; }
echo a > "$M/r/a.md"; mg add .; mg commit -qm a
mk() { jq -nc --arg c "$1" --arg d "$2" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | "$H/guard" 2>&1 >/dev/null && echo allow || echo deny; }
check "markers: clean commit passes" allow "$(mk 'git commit -am x' "$M/r")"
printf '<<<<<<< HEAD\na\n=======\nb\n>>>>>>> main\n' > "$M/r/a.md"
for c in 'git commit -am x' 'git add -A && git commit -m x' 'git merge --continue' 'git rebase --continue'; do
  check "markers: $c" deny "$(mk "$c" "$M/r" | tail -1)"
done
check "markers: cd into the repo, file named" 1 "$(mk 'cd r && git commit -am x' "$M" | grep -c 'still in: a.md')"
check "markers: git -C" deny "$(mk 'git -C r commit -am x' "$M" | tail -1)"
check "markers: other git commands pass" allow "$(mk 'git status; git diff' "$M/r")"
printf 'Title\n=======\n  <<<<<<< HEAD\n' > "$M/r/a.md"; check "markers: heading and indented example pass" allow "$(mk 'git commit -am x' "$M/r")"
rm -rf "$M"

G="$T/gh"; mkdir -p "$G/bin" "$G/w"
cat > "$G/bin/gh" <<'EOF'
#!/bin/sh
# gh pr view [x] … → $G/pr.json; gh issue view N -R o/r … → $G/issue-<o>-<r>-N.json; $G/fail makes every call fail.
[ ! -f "$G/fail" ] || { echo "HTTP 401 token ghp_should_not_show" >&2; exit 1; }
echo "$*" >> "$G/calls"
case "$1 $2" in "pr view") cat "$G/pr.json" ;; "pr diff") cat "$G/pr.diff" 2>/dev/null ;; "issue view") r=acme/web; [ "$4" != -R ] || r="$5"; cat "$G/issue-$(echo "$r" | tr / -)-$3.json" ;; *) exit 1 ;; esac
EOF
chmod +x "$G/bin/gh"; export G
yn() { if printf '%s\n' "$1" | grep -qF -- "$2"; then echo yes; else echo no; fi; }
prc() { jq -nc --arg c "$1" --arg d "${2:-$G/w}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}' | PATH="$G/bin:$PATH" "$H/pr-check" pre 2>&1 && echo allow || echo deny; }
# The task's issue: acme/web#50. #51 is a pull request.
echo '{"url":"https://github.com/acme/web/issues/50","updatedAt":"2026-12-23T01:00:00Z","state":"OPEN","body":""}' > "$G/issue-acme-web-50.json"
echo '{"url":"https://github.com/acme/web/pull/51","updatedAt":"2026-12-23T01:00:00Z"}' > "$G/issue-acme-web-51.json"
export AGENT_HUB_TASK_ISSUES='#50'
prv() { check "pr: $1" "$2" "$(prc "$3" "${4:-}" | tail -1)"; }
prv "--body with Closes"            allow 'gh pr create --title t --body "Closes #12"'
prv "--body= and other repo"        allow "gh pr create -t t --body='Refs acme/api#7'"
prv "-b, later line"                allow "gh pr create -t t -b 'x
fixes: #3'"
prv "No issue: reason"              allow "gh pr create -t t -b 'text
No issue: typo in the README'"
prv "No issue without a reason"     deny  "gh pr create -t t -b 'No issue:'"
prv "No issue placeholder"          deny  "gh pr create -t t -b 'No issue: <reason>'"
prv "missing link"                  deny  'gh pr create --title t --body "adds login"'
prv "link only in the title"        deny  'gh pr create --title "Fixes #3" --body "adds login"'
prv "number without a keyword"      deny  'gh pr create -t t -b "see #3"'
prv "empty body"                    deny  'gh pr create -t t -b ""'
prv "heredoc in \$(cat)"            allow "gh pr create -t t --body \"\$(cat <<'EOF'
Don't (worry) \"quotes\"
Resolves #5
EOF
)\""
prv "heredoc in \$(cat), no link"   deny  "gh pr create -t t --body \"\$(cat <<'EOF'
1) don't
EOF
)\""
prv "heredoc on stdin"              allow "gh pr create -t t --body-file - <<EOF
Closes #5
EOF"
prv "heredoc piped in"              allow "cat <<'EOF' | gh pr create -t t -F -
Closes #5
EOF"
prv "body file written in the command" allow "cat > /tmp/pr-check-none.md <<'EOF'
Closes #5
EOF
gh pr create -t t --body-file /tmp/pr-check-none.md"
prv "same, no link"                 deny  "cat > /tmp/pr-check-none.md <<'EOF'
nothing
EOF
gh pr create -t t --body-file /tmp/pr-check-none.md"
printf 'x\nCloses #9\n' > "$G/w/ok.md"; printf 'x\n' > "$G/w/no.md"
prv "--body-file, relative"         allow 'gh pr create -t t --body-file ok.md'
prv "--body-file after cd"          allow 'cd w && gh pr create -t t -F ok.md' "$G"
prv "--body-file without a link"    deny  'gh pr create -t t --body-file=no.md'
prv "--body \$(cat file)"           allow 'gh pr create -t t --body "$(cat ok.md)"'
prv "body in a variable"            allow 'B="Closes #4"; gh pr create -t t --body "$B"'
prv "url=\$(gh pr create …)"        deny  'url=$(gh pr create -t t --body-file no.md)'
prv "unknown variable"              deny  'gh pr create -t t --body "$BODY"'
prv "missing body file"             deny  'gh pr create -t t --body-file nope.md'
prv "--fill"                        deny  'git push && gh pr create --fill'
prv "--web"                         deny  'gh pr create --web'
prv "-R before the subcommand"      deny  'gh -R o/r pr create -t t -b x'
check "pr: --fill asks for --body-file" yes "$(o="$(prc 'gh pr create --fill')"; yn "$o" '--body-file')"
check "pr: message says what to add" yes "$(o="$(prc 'gh pr create -t t -b x')"; yn "$o" 'No issue: <reason>')"
prv "release PR"                    allow 'gh pr create --base deploy --head develop --title release --body ""'
prv "release PR with --fill"        allow 'gh pr create -B deploy -H develop --fill'
prv "deploy from another branch"    deny  'gh pr create -B deploy -H feat/x -t t -b x'
git init -q -b develop "$G/rel"
prv "release PR from the branch"    allow 'gh pr create --base deploy --title r --body x' "$G/rel"
prv "talk about it in a commit"     allow 'git commit -m "gh pr create --fill is blocked now"'
prv "talk about it in a heredoc"    allow "cat > notes.md <<'EOF'
gh pr create --fill
EOF"
prv "other gh commands"             allow 'gh pr view 3; gh pr list; gh issue create -t x -b y; gh pr merge 3'
printf '+++ b/docs/a b.md\n+<<<<<<< HEAD\n+x\n+=======\n+y\n+>>>>>>> main\n' > "$G/pr.diff"
check "merge: conflict markers in the PR block" "yes deny" "$(o="$(prc 'cd /tmp && gh pr merge 3 -R acme/api --merge')"; yn "$o" '3: docs/a b.md') $(prc 'gh pr merge 3' | tail -1)"
check "merge: markers block without a task issue too" deny "$(AGENT_HUB_TASK_ISSUES="" prc 'gh pr merge 3' | tail -1)"
printf '+++ b/docs/a.md\n+Title\n+=======\n+text <<<<<<< x\n->>>>>>> main\n' > "$G/pr.diff"
prv "merge: headings and removed markers pass" allow 'gh pr merge 3'
rm "$G/pr.diff"
check "pr: jq failing passes" allow "$(mkdir -p "$G/nojq"; printf '#!/bin/sh\nexit 1\n' > "$G/nojq/jq"; chmod +x "$G/nojq/jq"
  jq -nc '{tool_name: "Bash", tool_input: {command: "gh pr create --fill"}}' | PATH="$G/nojq:$PATH" "$H/pr-check" pre && echo allow || echo deny)"

check "pr: task without an issue passes" allow "$(AGENT_HUB_TASK_ISSUES="" prc 'gh pr create --fill')"
check "pr: only a pull request was named, passes" allow "$(AGENT_HUB_TASK_ISSUES="#51" prc 'gh pr create -t t -b x')"
check "pr: issue in another repo counts" deny "$(AGENT_HUB_TASK_ISSUES="#51 acme/web#50" prc 'gh pr create -t t -b x' | tail -1)"
check "pr: gh failing passes" allow "$(touch "$G/fail"; prc 'gh pr create -t t -b x'; rm "$G/fail")"
stp() { jq -nc --arg d "$G/w" --argjson a "${2:-false}" '{cwd: $d, stop_hook_active: $a}' | AGENT_HUB_TASK_START="$1" PATH="$G/bin:$PATH" "$H/pr-check" stop; }
o="$(stp 1800000000)"   # the run started after the issue's last update
check "issue stop: untouched issue blocks" block "$(printf '%s' "$o" | jq -r .decision)"
check "issue stop: names it" yes "$(yn "$o" 'acme/web#50')"
check "issue stop: second stop passes" "" "$(stp 1800000000 true)"
check "issue stop: updated during the run passes" "" "$(stp 1700000000)"
check "issue stop: task without an issue passes" "" "$(AGENT_HUB_TASK_ISSUES="" stp 1800000000)"
check "issue stop: a pull request is not an issue" "" "$(AGENT_HUB_TASK_ISSUES="#51" stp 1800000000)"
check "issue stop: merge task passes" "" "$(AGENT_HUB_ALLOW_MERGE=1 stp 1800000000)"
git init -q -b main "$G/w"; gw() { git -C "$G/w" -c user.name=t -c user.email=t@t "$@"; }; echo a > "$G/w/f"; gw add f; gw commit -qm a; first="$(gw rev-parse HEAD)"
check "issue stop: task that changed nothing passes" "" "$(AGENT_HUB_TASK_SHA="$first" stp 1800000000)"
echo b > "$G/w/f"; check "issue stop: uncommitted change blocks" block "$(AGENT_HUB_TASK_SHA="$first" stp 1800000000 | jq -r .decision)"
gw commit -qam b; check "issue stop: committed change blocks" block "$(AGENT_HUB_TASK_SHA="$first" stp 1800000000 | jq -r .decision)"
check "issue stop: a commit that is gone does not count as unchanged" block "$(AGENT_HUB_TASK_SHA=0123456789012345678901234567890123456789 stp 1800000000 | jq -r .decision)"
stx() { jq -nc --arg d "$G/w" --arg m "$1" '{cwd: $d, stop_hook_active: false, last_assistant_message: $m}' | AGENT_HUB_TASKS_DIR="$G/tk" AGENT_HUB_TASK_ID=t AGENT_HUB_TASK_START=1800000000 PATH="$G/bin:$PATH" "$H/pr-check" stop | jq -r .decision; }
mkdir -p "$G/tk/t"; o="$(stx 'Left: docs/plans/x.md, next')"; echo "150 156005" > "$G/tk/t/context"
check "issue stop: not when the task stops at its context limit, unless it is complete" "block||block" "$o|$(stx 'done
Left: docs/plans/x.md, next')|$(stx '**Left:** nothing')"
check "issue stop: gh failing passes" "" "$(touch "$G/fail"; stp 1800000000 2>&1; rm "$G/fail")"

prp() { # prp <command> [tool_response JSON]: the context pr-check post adds
  jq -nc --arg c "$1" --arg d "$G/w" --argjson r "${2:-{\"stdout\":\"https://github.com/acme/web/pull/8\"\}}" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, tool_response: $r}' \
    | PATH="$G/bin:$PATH" "$H/pr-check" post | jq -r '.hookSpecificOutput.additionalContext // empty'
}
pr() { jq -nc --arg s "$1" --arg b "$2" --arg h "${3:-feat/x}" --arg t "${4:-develop}" '{state: $s, body: $b, headRefName: $h, baseRefName: $t, url: "https://github.com/acme/web/pull/8"}' > "$G/pr.json"; }
iss() { jq -nc --arg s "$2" --arg b "$3" '{state: $s, body: $b}' > "$G/issue-$1.json"; }
iss acme-web-12 OPEN '- [x] a
- [ ] b SECRET-TEXT
  * [ ] c'; iss acme-api-7 OPEN 'no boxes'
pr OPEN 'Closes #12, refs acme/api#7'
o="$(prp 'gh pr create -t t -b "Closes #12"')"
check "pr created: open boxes counted" yes "$(yn "$o" 'acme/web#12 has 2 open')"
check "pr created: issue without boxes left out" no "$(yn "$o" 'acme/api#7')"
check "pr created: no issue text in the message" no "$(yn "$o" SECRET-TEXT)"
check "pr created: failed command is silent" "" "$(prp 'gh pr create -t t -b "Closes #12"' '"Error: Exit code 1"')"
iss acme-web-12 OPEN '- [x] a'
check "pr created: all ticked is silent" "" "$(prp 'gh pr create -t t -b "Closes #12"')"
pr MERGED 'Closes #12
Fixes acme/api#7'; iss acme-web-12 CLOSED '- [ ] a'
o="$(prp 'gh pr merge 8 --squash')"
check "pr merged: closed with open boxes" yes "$(yn "$o" 'acme/web#12 is closed with 1 open')"
check "pr merged: issue in another repo still open" yes "$(yn "$o" 'acme/api#7 is still open')"
check "pr merged: parent epic" yes "$(yn "$o" 'epic')"
: > "$G/calls"; prp 'gh pr merge 8 -R acme/web --squash --subject "x y"' >/dev/null
check "pr merged: asks gh about that PR" yes "$(yn "$(cat "$G/calls")" 'pr view 8 -R acme/web')"
pr OPEN 'Closes #12'; check "pr merged: --auto not merged yet is silent" "" "$(prp 'gh pr merge 8 --auto')"
pr MERGED 'Closes #12' develop deploy; check "pr merged: release is silent" "" "$(prp 'gh pr merge 8 --merge')"
pr MERGED 'Closes #12'; touch "$G/fail"
check "pr: gh failure after create is silent" "" "$(prp 'gh pr create -t t -b "Closes #12"' 2>&1)"
check "pr: gh failure after merge is silent" "" "$(prp 'gh pr merge 8' 2>&1)"
rm "$G/fail"; check "pr: other commands are silent" "" "$(prp 'gh pr view 8')"

# context-stop: once at 90% of the limit and once at it, from the transcript's last answer.
C="$T/ctx"; mkdir -p "$C/tasks/t1" "$C/repo"; git init -q "$C/repo"
used() { printf '{"type":"assistant","isSidechain":%s,"message":{"usage":{"input_tokens":5,"cache_read_input_tokens":%s,"cache_creation_input_tokens":1000}}}\n' "${2:-false}" "$1" >> "$C/log"; }
ctx() { # ctx [more input]: the level told, "-" for nothing
  local none='{}'; o="$(jq -nc --arg t "$C/log" --arg c "$C/repo" --argjson m "${1:-$none}" '{transcript_path: $t, cwd: $c} + $m' \
    | AGENT_HUB_TASKS_DIR="$C/tasks" AGENT_HUB_TASK_ID="${ID-t1}" "$H/context-stop" | jq -r .hookSpecificOutput.additionalContext)"
  case "$o" in '') echo - ;; *'Left: nothing'*) printf '%s\n' "$o" | grep -oE '[0-9]+k' | head -1 ;; *) echo "? $o" ;; esac
}
used 170000; used 300000 true; check "context: under 180k, a subagent's answer does not count" - "$(ctx)"
used 185000
check "context: silent in a subagent, a merge task, outside a task" "- - -" "$(ctx '{"agent_id":"a"}') $(AGENT_HUB_ALLOW_MERGE=1 ctx) $(ID= ctx)"
touch "$C/repo/.git/MERGE_HEAD"; o="$(ctx)"; rm "$C/repo/.git/MERGE_HEAD"
check "context: not in the middle of a merge, then told once" "- 186k -" "$o $(ctx) $(ctx)"
used 205000; check "context: again at 200k, once" "206k -" "$(ctx) $(ctx)"
check "context: noted for proj status" "180 186005|200 206005|" "$(tr '\n' '|' < "$C/tasks/t1/context")"
lim() { mkdir -p "$C/tasks/$2"; AGENT_HUB_CONTEXT_MAX="$1" ID="$2" ctx; }
check "context: another limit, also one that is no number" "206k - 206k" "$(lim 100000 l1) $(lim 300000 l2) $(lim 200k l3)"
check "context: another limit is noted as such" 100 "$(cut -d' ' -f1 "$C/tasks/l1/context")"
raw() { mkdir -p "$C/tasks/$2"; jq -nc --arg t "$C/log" --arg c "$C/repo" '{transcript_path: $t, cwd: $c}' | AGENT_HUB_CONTEXT_MAX="$1" AGENT_HUB_TASKS_DIR="$C/tasks" AGENT_HUB_TASK_ID="$2" "$H/context-stop" | jq -r .hookSpecificOutput.additionalContext; }
part() { printf '%s' "$1" | grep -oE "$2" | head -1; }
o="$(raw 220000 l4)"; check "context: before the limit: the piece in hand, checks and PR, what to read next" "piece in hand|pull request are left, finish those|\"Read next\"" "$(part "$o" 'piece in hand')|$(part "$o" 'pull request are left, finish those')|$(part "$o" '"Read next"')"
check "context: at the limit" "That is the limit" "$(part "$(raw 200000 l5)" 'That is the limit')"
check "context: no record folder, silent" - "$(ID=gone ctx 2>/dev/null)"
head -c 400000 /dev/zero | tr '\0' x | jq -Rc '{type: "user", text: .}' >> "$C/log"; mkdir "$C/tasks/t2"
check "context: found before a long tail" 206k "$(ID=t2 ctx)"

# pause-push: after a stop at the context limit no commit stays on this machine only.
P="$T/pp"; mkdir -p "$P/t"; git init -q --bare -b main "$P/o.git"; git clone -q "$P/o.git" "$P/r" 2>/dev/null; R="$P/r"
gp() { git -C "$R" -c user.name=t -c user.email=t@t "$@"; }
git -C "$R" config user.name t; git -C "$R" config user.email t@t; git -C "$R" switch -q -c main 2>/dev/null
echo a > "$R/a"; gp add a; gp commit -q -m a; gp push -q origin main 2>/dev/null; gp remote set-head origin main; gp switch -q -c agent/p1
pp() { rm -f "$P/t/pushed"; "$H/pause-push" "$P/t" "$R"; cat "$P/t/pushed" 2>/dev/null || echo -; }
on() { git -C "$P/o.git" rev-parse -q --verify "refs/heads/$1" 2>/dev/null; }
report() { jq -nc --arg r "$1" '{type: "result", result: $r}' > "$P/t/log.jsonl"; }
report "Left: docs/plans/x.md, next"
check "pause-push: nothing without a context notice" - "$(pp)"
echo "150 156005" > "$P/t/context"; gp commit -q --allow-empty -m one; echo b > "$R/a"; echo n > "$R/new"
o="$(pp)"; check "pause-push: commits tracked changes, pushes, names new files" "pushed agent/p1 ($(gp rev-parse --short HEAD)), with a wip commit of the uncommitted changes, 1 new file(s) not in git stay here" "$o"
check "pause-push: the branch is on the remote, the new file untouched" "$(gp rev-parse HEAD) b n" "$(on agent/p1) $(git -C "$P/o.git" show agent/p1:a) $(cat "$R/new")"
rm "$R/new"; report "Left: nothing"; gp commit -q --allow-empty -m two; check "pause-push: a finished task is left alone" - "$(pp)"
report "no line"; printf 'ghp_%s\n' "$(printf 'a%.0s' $(seq 36))" > "$R/a"
o="$(pp)"; check "pause-push: the guard keeps a token out of the commit" "yes yes" "$(case "$o" in *"possible secret"*) echo yes ;; esac) $([ "$(on agent/p1)" = "$(gp rev-parse HEAD)" ] && git -C "$P/o.git" show agent/p1:a | grep -q '^b$' && [ -n "$(git -C "$R" diff --name-only)" ] && echo yes)"
gp checkout -q a; gp commit -q --amend --allow-empty -m rewritten; old="$(on agent/p1)"
check "pause-push: never forces" "not pushed: git push failed (stderr.log) $old" "$(pp) $(on agent/p1)"
m="$(on main)"; gp switch -q main; gp commit -q --allow-empty -m direct
check "pause-push: never the default branch" "not pushed: main is not a task branch $m" "$(pp) $(on main)"
git -C "$R" switch -q agent/p1; touch "$R/.git/MERGE_HEAD"; check "pause-push: not in the middle of a merge" "not pushed: a merge or rebase is not finished" "$(pp)"; rm "$R/.git/MERGE_HEAD"
git -C "$R" remote remove origin; check "pause-push: no remote" "not pushed: no remote" "$(pp)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
