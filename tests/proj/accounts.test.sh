#!/bin/bash
# lib/accounts.sh. Alone: bash tests/proj.test.sh accounts
. "$(dirname "$0")/setup.sh"

# Helper accounts (Codex logins), listed apart and linked from Claude accounts.
mkdir -p "$AGENT_HUB_HOME/accounts/acct" "$AGENT_HUB_HOME/accounts/two" "$AGENT_HUB_HOME/helpers/codex/main"
check "no helper account: label -" - "$(helper_label acct codex)"
helper_set_link acct codex main; helper_set_link two codex main
check "link read back" main "$(helper_link acct codex)"
check "linked without login" "main(no login)" "$(helper_label acct codex)"
echo '{}' > "$AGENT_HUB_HOME/helpers/codex/main/auth.json"
check "linked and logged in" main "$(helper_label acct codex)"
check "one Codex account shared by two Claude accounts" "acct two" "$(helper_users codex main)"
helper_set_link two codex ""
check "unlink removes the line" "" "$(helper_link two codex)"
check "unlink keeps other tools" 0 "$(grep -c . "$AGENT_HUB_HOME/accounts/two/helpers" || true)"
printf 'PROJECT_NAME=hp\nACCOUNT=acct\n' > "$(env_file hp)"; printf 'PROJECT_NAME=hq\nACCOUNT=two\n' > "$(env_file hq)"
check "project mounts its account's Codex account" "$AGENT_HUB_HOME/helpers/codex/main" "$(helper_mount hp codex)"
check "project without one gets its own empty folder" "$AGENT_HUB_HOME/helpers/none/hq/codex" "$(helper_mount hq codex)"
check "helper_need refuses an account without one" "has no codex account" "$( (helper_need hq codex) 2>&1 | grep -o 'has no codex account')"
check "helper rm refuses while in use" "is used by: acct" "$( (helper_rm codex main) 2>&1 | grep -o 'is used by: acct')"
rm -f "$(env_file hp)" "$(env_file hq)"

# Logins kept in accounts/<alias>/codex before helper accounts move to helpers/codex/<alias>.
mkdir -p "$AGENT_HUB_HOME/accounts/old/codex" "$AGENT_HUB_HOME/accounts/empty/codex"
echo '{}' > "$AGENT_HUB_HOME/accounts/old/codex/auth.json"
helpers_migrate 2>/dev/null
check "migrate: login moved" yes "$(helper_state codex old)"
check "migrate: account linked" old "$(helper_link old codex)"
check "migrate: empty folder dropped, not linked" "no -" "$([ -e "$AGENT_HUB_HOME/accounts/empty/codex" ] && echo yes || echo no) $(helper_label empty codex)"
check "migrate: runs once" "" "$(helpers_migrate 2>&1)"

finish
