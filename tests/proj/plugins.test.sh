#!/bin/bash
# lib/plugins.sh. Alone: bash tests/proj.test.sh plugins
. "$(dirname "$0")/setup.sh"

# Plugins: marketplace clones on the host, per-project managed settings.
src="$(mktemp -d)"; mkdir -p "$src/.claude-plugin"
printf '{"name":"pony-mkt","plugins":[{"name":"ponytail","source":"./"}]}\n' > "$src/.claude-plugin/marketplace.json"
git -C "$src" init -q -b main && git -C "$src" add -A && git -C "$src" -c user.name=t -c user.email=t@t commit -q -m init
plugin_source add "file://$src" >/dev/null
check "source add names the folder after marketplace.json" yes "$([ -f "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json" ] && echo yes || echo no)"
check "source add leaves no temp folder" "" "$(ls -A "$PLUGINS_DIR" | grep '^\.add' || true)"
check "source add refuses an existing marketplace" "already exists" "$( (plugin_source add "file://$src") 2>&1 | grep -o 'already exists' || true)"
check "source ls lists plugins" 1 "$(plugin_source ls | grep -c 'pony-mkt.*plugins: ponytail')"
rm -rf "$src"
mkdir -p "$AGENT_HUB_HOME/harness/.claude-plugin"
printf '{"name":"devsosin-harness","plugins":[{"name":"harness"}]}\n' > "$AGENT_HUB_HOME/harness/.claude-plugin/marketplace.json"
printf 'PROJECT_NAME=p1\nHARNESS_DIR=%s\n' "$AGENT_HUB_HOME/harness" > "$(env_file p1)"
printf 'PROJECT_NAME=p2\nHARNESS_DIR=%s\n' "$AGENT_HUB_HOME/harness" > "$(env_file p2)"
sf="$(settings_file p1)"
ensure_settings p1
check "default settings: harness on" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$sf")"
check "default settings: harness not a cached managed plugin" "null null" "$(jq -r '"\(.enabledPlugins["harness@devsosin-harness"]) \(.extraKnownMarketplaces["devsosin-harness"])"' "$sf")"
ino="$(stat -f %i "$sf")"
plugin_add p1 ponytail@pony-mkt --env PONYTAIL_DEFAULT_MODE=full --env X=a=b >/dev/null
check "add lists a local-source plugin for --plugin-dir" ponytail@pony-mkt "$(jq -r '.env.AGENT_HUB_PLUGINS' "$sf")"
check "add: local-source plugin not a cached managed plugin" "null null" "$(jq -r '"\(.enabledPlugins["ponytail@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"])"' "$sf")"
check "add sets env options" full "$(jq -r '.env.PONYTAIL_DEFAULT_MODE' "$sf")"
check "env value keeps '='" a=b "$(jq -r '.env.X' "$sf")"
check "settings rewritten in place (bind mount keeps the inode)" "$ino" "$(stat -f %i "$sf")"
check "other project unaffected" null "$(ensure_settings p2; jq '.env.AGENT_HUB_PLUGINS' "$(settings_file p2)")"
check "ls does not show the list as env" 0 "$(plugin_ls p1 | grep -c AGENT_HUB_PLUGINS || true)"
# Remote sources and strict:false entries without a plugin.json stay managed plugins (Claude's cache).
jq '.plugins += [{name: "remote", source: {source: "git-subdir", url: "https://example.com/r.git", path: "p"}},
  {name: "loose", source: "./loose", strict: false}]' "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json" > "$AGENT_HUB_HOME/m.json"
mv "$AGENT_HUB_HOME/m.json" "$PLUGINS_DIR/pony-mkt/.claude-plugin/marketplace.json"; mkdir -p "$PLUGINS_DIR/pony-mkt/loose"
plugin_add p1 remote@pony-mkt >/dev/null; plugin_add p1 loose@pony-mkt >/dev/null
check "add: remote source is a managed plugin" "true true /opt/plugins/pony-mkt ponytail@pony-mkt" \
  "$(jq -r '"\(.enabledPlugins["remote@pony-mkt"]) \(.enabledPlugins["loose@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"].source.path) \(.env.AGENT_HUB_PLUGINS)"' "$sf")"
check "ls shows both kinds" 1 "$(plugin_ls p1 | grep -c "harness@devsosin-harness, ponytail@pony-mkt, remote@pony-mkt, loose@pony-mkt ")"
plugin_rm p1 remote@pony-mkt >/dev/null
check "rm of one managed plugin keeps the marketplace for the other" /opt/plugins/pony-mkt "$(jq -r '.extraKnownMarketplaces["pony-mkt"].source.path' "$sf")"
plugin_rm p1 loose@pony-mkt >/dev/null
check "rm of the last managed plugin drops the marketplace" "null ponytail@pony-mkt" "$(jq -r '"\(.extraKnownMarketplaces["pony-mkt"]) \(.env.AGENT_HUB_PLUGINS)"' "$sf")"
check "ls shows plugins and env" 1 "$(plugin_ls p1 | grep -c 'ponytail@pony-mkt.*PONYTAIL_DEFAULT_MODE=full')"
plugin_add p1 ponytail@pony-mkt --env X= >/dev/null
check "KEY= removes an env option" null "$(jq '.env.X' "$sf")"
check "unknown plugin refused" "no plugin" "$( (plugin_add p1 nope@pony-mkt) 2>&1 | grep -o 'no plugin' || true)"
check "unknown marketplace refused" "no plugin" "$( (plugin_add p1 x@missing) 2>&1 | grep -o 'no plugin' || true)"
check "bad --env refused" "KEY=VALUE" "$( (plugin_add p1 ponytail@pony-mkt --env 1X=y) 2>&1 | grep -o 'KEY=VALUE' || true)"
plugin_rm p1 ponytail@pony-mkt >/dev/null
check "rm takes it off the list" "null null" "$(jq -r '"\(.env.AGENT_HUB_PLUGINS) \(.enabledPlugins["ponytail@pony-mkt"])"' "$sf")"
check "rm of a listed plugin that is off refused" "is not on" "$( (plugin_rm p1 ponytail@pony-mkt) 2>&1 | grep -o 'is not on' || true)"
plugin_rm p1 harness@devsosin-harness >/dev/null
check "harness can be turned off" 0 "$(jq -r '.env.AGENT_HUB_HARNESS' "$sf")"
check "rm of a plugin that is off refused" "is not on" "$( (plugin_rm p1 harness@devsosin-harness) 2>&1 | grep -o 'is not on' || true)"
check "ls without harness when off" 0 "$(plugin_ls p1 | grep -c harness || true)"
plugin_add p1 harness@devsosin-harness >/dev/null
check "harness back on" "1 null" "$(jq -r '"\(.env.AGENT_HUB_HARNESS) \(.enabledPlugins["harness@devsosin-harness"])"' "$sf")"
# Settings from before: harness as a managed plugin (on), or removed with its marketplace left (off).
printf '{"extraKnownMarketplaces":{"devsosin-harness":{"source":{"source":"directory","path":"/opt/harness"}}},"enabledPlugins":{"harness@devsosin-harness":true,"x@y":true},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: harness on moves to the switch" "1 null null true" "$(jq -r '"\(.env.AGENT_HUB_HARNESS) \(.enabledPlugins["harness@devsosin-harness"]) \(.extraKnownMarketplaces["devsosin-harness"]) \(.enabledPlugins["x@y"])"' "$(settings_file p2)")"
printf '{"extraKnownMarketplaces":{"devsosin-harness":{"source":{"source":"directory","path":"/opt/harness"}}},"enabledPlugins":{},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: harness off stays off" 0 "$(jq -r '.env.AGENT_HUB_HARNESS' "$(settings_file p2)")"
# Settings from before: local-source plugins as managed plugins move to the list; remote ones stay.
printf '{"extraKnownMarketplaces":{"pony-mkt":{"source":{"source":"directory","path":"/opt/plugins/pony-mkt"}}},"enabledPlugins":{"ponytail@pony-mkt":true,"remote@pony-mkt":true},"env":{"PONYTAIL_DEFAULT_MODE":"full"}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: local plugin moves to the list, remote stays" "ponytail@pony-mkt null true /opt/plugins/pony-mkt full" \
  "$(jq -r '"\(.env.AGENT_HUB_PLUGINS) \(.enabledPlugins["ponytail@pony-mkt"]) \(.enabledPlugins["remote@pony-mkt"]) \(.extraKnownMarketplaces["pony-mkt"].source.path) \(.env.PONYTAIL_DEFAULT_MODE)"' "$(settings_file p2)")"
printf '{"extraKnownMarketplaces":{"pony-mkt":{"source":{"source":"directory","path":"/opt/plugins/pony-mkt"}}},"enabledPlugins":{"ponytail@pony-mkt":true},"env":{}}\n' > "$(settings_file p2)"
ensure_settings p2
check "old settings: marketplace dropped when no managed plugin is left" "ponytail@pony-mkt {}" \
  "$(jq -c -r '"\(.env.AGENT_HUB_PLUGINS) \(.extraKnownMarketplaces)"' "$(settings_file p2)")"

# agent-run's --plugin-dir folders (image/plugin-dirs) for container paths under a fake /opt.
opt="$(mktemp -d)"; mkdir -p "$opt/harness/plugins" "$opt/plugins/rooted/.claude-plugin" "$opt/plugins/rooted/plugins/x"
ln -s "$PLUGINS_DIR/pony-mkt" "$opt/plugins/pony-mkt"
echo '{"name":"rooted","metadata":{"pluginRoot":"./plugins"},"plugins":[{"name":"x","source":"x"}]}' > "$opt/plugins/rooted/.claude-plugin/marketplace.json"
echo '{"env":{"AGENT_HUB_PLUGINS":"ponytail@pony-mkt x@rooted remote@pony-mkt gone@nowhere"}}' > "$opt/s.json"
pd() { AGENT_HUB_SETTINGS="$opt/s.json" AGENT_HUB_OPT="$opt" "$REPO_DIR/image/plugin-dirs" "$@"; }
check "plugin-dirs: harness, then each listed local plugin folder" "$opt/harness/plugins $opt/plugins/pony-mkt $opt/plugins/rooted/plugins/x" "$(pd 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
check "plugin-dirs: warns about plugins it cannot load" 2 "$(pd 2>&1 >/dev/null | grep -c 'skipped')"
echo '{"env":{"AGENT_HUB_HARNESS":"0"}}' > "$opt/s.json"
check "plugin-dirs: harness off, nothing listed" "" "$(pd)"
check "plugin-dirs: one plugin's folder" "$opt/plugins/rooted/plugins/x" "$(pd "$opt/plugins/rooted" x)"
check "plugin-dirs: strict:false needs a plugin.json" 1 "$(pd "$opt/plugins/pony-mkt" loose >/dev/null; echo $?)"
mkdir -p "$opt/plugins/pony-mkt/loose/.claude-plugin"; echo '{"name":"loose"}' > "$opt/plugins/pony-mkt/loose/.claude-plugin/plugin.json"
check "plugin-dirs: strict:false with a plugin.json loads" "$opt/plugins/pony-mkt/loose" "$(pd "$opt/plugins/pony-mkt" loose)"
rm -rf "$opt"
rm -f "$(env_file p1)" "$(env_file p2)" "$sf" "$(settings_file p2)"

# Settings profiles: common + team rules go into the project's managed settings; plugins and env stay.
printf 'PROJECT_NAME=prof\nPROJECT_DIR=/w/prof\n' > "$(env_file prof)"
ensure_settings prof
s="$(settings_file prof)"
check "profile: dev by default" dev "$(project_profile prof)"
check "profile: common env deny" yes "$(jq -e '.permissions.deny | index("Read(//**/.env)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: guard hook" yes "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$s" | grep -q hooks/guard && echo yes || echo no)"
check "profile: work log hook" yes "$(jq -r '.hooks.Stop[0].hooks[0].command' "$s" | grep -q hooks/worklog && echo yes || echo no)"
check "profile: dev does not deny push" no "$(jq -e '.permissions.deny | index("Bash(git push*)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: dev has the Rust stop check" yes "$(jq -r '.hooks.Stop[].hooks[].command' "$s" | grep -q 'rust-check stop' && echo yes || echo no)"
check "profile: dev has the Rust edit check" yes "$(jq -r '.hooks.PostToolUse[].hooks[].command' "$s" | grep -q 'rust-check edit' && echo yes || echo no)"
check "profile: harness switch kept" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$s")"
write_settings prof '.env.FOO = "1"'
cmd_profile prof marketing >/dev/null
check "profile: switched" marketing "$(project_var prof PROFILE)"
check "profile: marketing denies push" yes "$(jq -e '.permissions.deny | index("Bash(git push*)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: marketing has no Rust checks" no "$(jq -r '[.hooks[][].hooks[].command] | join(" ")' "$s" | grep -q rust-check && echo yes || echo no)"
check "profile: common deny kept" yes "$(jq -e '.permissions.deny | index("Read(//**/.env)")' "$s" >/dev/null && echo yes || echo no)"
check "profile: env kept on switch" 1 "$(jq -r .env.FOO "$s")"
check "profile: hooks not doubled" 1 "$(jq '.hooks.PreToolUse | length' "$s")"
check "profile: unknown profile refused" "unknown profile" "$( (cmd_profile prof sales) 2>&1 | grep -o 'unknown profile' || true)"
check "profile: show" "prof: marketing" "$(cmd_profile prof)"
check "profile: name in env for the work log" marketing "$(jq -r .env.AGENT_HUB_PROFILE "$s")"
check "profile: project dir in env for the guard" /w/prof "$(jq -r .env.AGENT_HUB_PROJECT_DIR "$s")"
check "profile: not listed as a plugin option" "prof: harness@devsosin-harness  env: FOO=1" "$(plugin_ls prof)"

finish
