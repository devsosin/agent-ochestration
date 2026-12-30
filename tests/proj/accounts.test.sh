#!/bin/bash
# lib/accounts.sh. Alone: bash tests/proj.test.sh accounts
. "$(dirname "$0")/setup.sh"

# GitHub: one token and commit name for all projects, taken over from the accounts when they agree.
acc() { mkdir -p "$HUB/accounts/$1"; printf '%s' "$2" > "$HUB/accounts/$1/gh.token"; printf 'GIT_AUTHOR_NAME=%s\nGIT_AUTHOR_EMAIL=a@x\nEXTRA=1\n' "$3" > "$HUB/accounts/$1/git.env"; }
mode() { ls -ld "$1" | cut -c1-10; }
acc one tok-same Ann; acc two tok-other Ann
o="$( (github_ready) 2>&1)" && rc=0 || rc=$?
check "github: different tokens stop and name the choice" "1 one two proj github use" "$rc $(printf '%s' "$o" | grep -oE 'one two|proj github use' | tr '\n' ' ' | sed 's/ $//')"
check "github: no token value in the message" "" "$(printf '%s' "$o" | grep -o tok- || true)"
check "github: the list shows commit names only" "  one          commits as Ann <a@x>" "$(cmd_github | sed -n 2p)"
cmd_github use two >/dev/null
check "github use: that account's" "tok-other 1" "$(cat "$HUB/github/gh.token") $(grep -c '^GIT_AUTHOR_NAME=Ann$' "$HUB/github/git.env")"
check "github: private files" "drwx------ -rw-------" "$(mode "$HUB/github") $(mode "$HUB/github/gh.token")"
rm -r "$HUB/github"; acc two tok-same Ann; github_ready 2>/dev/null
check "github: equal ones are taken over by themselves" "tok-same" "$(cat "$HUB/github/gh.token")"
check "github: the accounts keep their files" "tok-same" "$(cat "$HUB/accounts/one/gh.token")"
ino="$(ls -i "$HUB/github/gh.token" | awk '{print $1}')"
printf 'tok-new\nBob\nb@x\n' | cmd_github set >/dev/null
check "github set: in place, other variables stay" "$ino tok-new Bob <b@x> 1" "$(ls -i "$HUB/github/gh.token" | awk '{print $1}') $(cat "$HUB/github/gh.token") $(github_who "$HUB/github") $(grep -c '^EXTRA=1' "$HUB/github/git.env")"
printf '\nBob\nc@x\n' | cmd_github set >/dev/null; check "github set: an empty token keeps the current one" "tok-new" "$(cat "$HUB/github/gh.token")"
check "github: status shows no value" "all projects: token=yes  commits as Bob <c@x>" "$(cmd_github)"
rm -r "$HUB/github" "$HUB/accounts"; (github_ready) 2>/dev/null; check "github: none anywhere still starts" 0 "$(wc -c < "$HUB/github/gh.token" | tr -d ' ')"

# Helper accounts (Codex logins): each run takes the one used least.
future=$(( $(date +%s) + 3600 )); mkdir -p "$HUB/usage/helpers"
login() { mkdir -p "$HUB/helpers/codex/$1"; echo '{}' > "$HUB/helpers/codex/$1/auth.json"; }
lim() { printf '{"tool":"codex","checked_at":1,"plan":"plus","windows":[{"name":"5h","used":%s,"resets_at":%s},{"name":"7d","used":0.1,"resets_at":%s}],"error":%s}\n' "$2" "${4:-$future}" "$future" "${3:-null}" > "$(helper_usage_file codex "$1")"; }
check "codex: none logged in" "" "$(pick_helper codex)"
check "codex: and that is said" "no logged-in codex account" "$( (need_helper codex) 2>&1 | grep -o 'no logged-in codex account')"
login c1; mkdir -p "$HUB/helpers/codex/out"
check "codex: the only login" c1 "$(pick_helper codex fresh)"
login c2; lim c1 0.5; lim c2 0.3; check "codex: the least used" c2 "$(pick_helper codex)"
lim c2 0.95 null 1; check "codex: a window past its reset is empty" c2 "$(pick_helper codex)"
lim c2 0 '"HTTP 401"'; check "codex: one that does not answer comes last" c1 "$(pick_helper codex)"
lim c2 0.3; touch -t 202001010000 "$(helper_usage_file codex c1)"
check "codex: old limits are read again first" c1 "$( (helper_usage_refresh() { lim "$2" 0.01; }; pick_helper codex fresh) )"
check "codex: a named one must be logged in" "is not logged in" "$( (need_helper codex out) 2>&1 | grep -o 'is not logged in')"
mkdir -p "$HUB/tasks/demo/x1"; printf 'PROJECT=demo\nAGENT=codex\nHELPER=c1\n' > "$HUB/tasks/demo/x1/meta"
check "helper rm refuses while a task runs on it" "running task x1" "$( (running_tasks() { echo "$HUB/tasks/demo/x1"; }; helper_rm codex c1) 2>&1 | grep -o 'running task x1')"
check "helper ls: login, limits, running task" "    - x1  demo" "$(running_tasks() { echo "$HUB/tasks/demo/x1"; }; helper_ls | grep -A1 '^  c1 .*(plus)' | tail -1)"

finish
