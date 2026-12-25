#!/bin/bash
# lib/hub.sh. Alone: bash tests/proj.test.sh hub
. "$(dirname "$0")/setup.sh"

# Hub settings follow WORKSPACE_ROOT / AGENT_HUB_HOME.
s="$(WORKSPACE_ROOT="$HOME/Storage" hub_settings)"
check "hub settings: workspace read rule" yes "$(jq -e '.permissions.allow | index("Read(~/Storage/**)")' "$s" >/dev/null && echo yes || echo no)"
check "hub settings: accounts deny follows hub home" "Read(/$AGENT_HUB_HOME/accounts/**)" "$(jq -r '.permissions.deny[0]' "$s")"
check "hub settings: plain additionalDirectories" "$HOME/Storage" "$(jq -r '.permissions.additionalDirectories[0]' "$s")"

check "hub settings: may edit only its own project notes" "Edit(/$AGENT_HUB_HOME/hub/projects/**)" "$(jq -r '.permissions.allow[] | select(test("^(Edit|Write)"))' "$s")"
check "hub settings: hooks point at this repo and hub home" 4 "$(jq -r '.hooks[][].hooks[].command' "$s" | grep -cE "^'$REPO_DIR/hub/hooks/hub-notes' (forget|prompt|pre|post) '$AGENT_HUB_HOME'\$")"

check "hub may manage plugin sources" yes "$(jq -e '.permissions.allow | index("Bash(proj plugin source*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may list and update reference repos" yes "$(jq -e '.permissions.allow | index("Bash(proj ref ls*)") and index("Bash(proj ref update*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may not mount reference repos unasked" no "$(jq -e '.permissions.allow | index("Bash(proj ref add*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub may check and update knowledge" yes "$(jq -e '.permissions.allow | index("Bash(proj knowledge status*)") and index("Bash(proj knowledge update*)")' "$s" >/dev/null && echo yes || echo no)"
check "hub has no allow rule for per-project plugin add/rm" 0 "$(jq '[.permissions.allow[] | select(test("proj plugin \\*|proj plugin [^sl]"))] | length' "$s")"

# proj hub use: only to an account whose host Claude config is logged in; writes HUB_ACCOUNT.
hh="$(mktemp -d)"; mkdir -p "$hh/.claude-ready"; echo '{"oauthAccount":{}}' > "$hh/.claude-ready/.claude.json"
check "hub use refuses an account that is not logged in" "not set up" "$( (HOME="$hh"; launchctl() { return 1; }; cmd_hub use nope) 2>&1 | grep -o 'not set up' || true)"
( HOME="$hh"; launchctl() { return 1; }; cmd_hub use ready ) >/dev/null
check "hub use writes HUB_ACCOUNT" "HUB_ACCOUNT=ready" "$(grep '^HUB_ACCOUNT=' "$AGENT_HUB_HOME/config")"
( HOME="$hh"; launchctl() { return 1; }; cmd_hub use ready ) >/dev/null
check "hub use keeps one HUB_ACCOUNT line" 1 "$(grep -c '^HUB_ACCOUNT=' "$AGENT_HUB_HOME/config")"
rm -rf "$hh"

finish
