#!/bin/bash
# lib/core.sh. Alone: bash tests/proj.test.sh core
. "$(dirname "$0")/setup.sh"

check "compose name lowercases and maps dots" "proj-sosincommerce-be" "$(compose_name SosinCommerce-BE)"
check "compose name keeps underscores"        "proj-my_app-v2" "$(compose_name my_app.v2)"
check "container name"                         "proj-coffee-agent-1" "$(container coffee)"

for n in coffee SosinCommerce-BE a.b_c 9lives; do
  check "valid name $n" yes "$(valid_name "$n" && echo yes || echo no)"
done
for n in "" -lead .hidden "has space" "a/b" '$(x)'; do
  check "invalid name '$n'" no "$(valid_name "$n" && echo yes || echo no)"
done

check "tilde shortens home paths" "~/Storage/agents/x" "$(tilde "$HOME/Storage/agents/x")"
check "tilde keeps other paths" "/Volumes/other/x" "$(tilde /Volumes/other/x)"

# Volumes of all projects (build queue, browsers): made once, writable for every container's user.
( docker() { echo "$*" >> "$AGENT_HUB_HOME/slots.log"; [ "$1 $2" != "volume inspect" ] || [ -f "$AGENT_HUB_HOME/slots.there" ]; }
  shared_volume "$SLOTS_VOLUME" agent-hub:base x; : > "$AGENT_HUB_HOME/slots.there"; shared_volume "$SLOTS_VOLUME" agent-hub:base x )
check "shared volume: created and opened once" "1 1" "$(grep -c '^volume create agent-hub-slots' "$AGENT_HUB_HOME/slots.log") $(grep -c 'agent-hub:base 1777 /shared' "$AGENT_HUB_HOME/slots.log")"

# Host pulls of GitHub repos use the host's gh login (no `gh auth setup-git` needed).
if command -v gh >/dev/null 2>&1; then
  check "host git: gh credential helper for github.com" "!$(command -v gh) auth git-credential" "$(host_git config --get credential.https://github.com.helper)"
fi

finish
