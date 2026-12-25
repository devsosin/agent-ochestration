# Plugins and settings profiles: the managed settings file of a project.
#
#? Project settings
#?   proj profile <name> [dev|marketing]         permission and hook profile
#?   proj plugin ls | <name> ls                  plugins on in every project / one project, and what it really loads
#?   proj plugin <name> add <plugin@marketplace> [--env KEY=VALUE]... | rm <plugin@marketplace>
#?   proj plugin source add <owner/repo|URL> | update [marketplace] | ls   marketplaces on the host

# Plugins with a local source folder are listed in env.AGENT_HUB_PLUGINS (agent-run --plugin-dir, image/plugin-dirs);
# others stay managed plugins (enabledPlugins + extraKnownMarketplaces) and keep the copy Claude cached first.
PLUGIN_JQ='def plugs: (.env.AGENT_HUB_PLUGINS // "") | split(" ") | map(select(. != ""));
  def setplugs(l): if (l | length) == 0 then del(.env.AGENT_HUB_PLUGINS) else .env.AGENT_HUB_PLUGINS = (l | unique | join(" ")) end;
  def tidy: (.enabledPlugins // {} | keys | map(sub("^.*@"; ""))) as $used
    | if .extraKnownMarketplaces then .extraKnownMarketplaces |= with_entries(select(.key as $m | any($used[]; . == $m))) else . end;
  '

# Marketplace repos are cloned on the host into $PLUGINS_DIR/<marketplace>/ and mounted read-only, so plugin
# code changes only here. Each project's managed settings (mounted read-only at
# /etc/claude-code/managed-settings.json) pick which plugins are on and their env options.

settings_file() { printf '%s/projects/%s.managed-settings.json' "$HUB" "$1"; }

ensure_settings() { # the image's managed settings + env, with the project's profile rules kept current
  local f n d p tmp; f="$(settings_file "$1")"; n="$(project_profile "$1")"
  d="$(project_var "$1" PROJECT_DIR 2>/dev/null || true)"
  [ -f "$f" ] || jq '.env = (.env // {})' "$REPO_DIR/image/managed-settings.json" > "$f"
  # Harness loads from /opt/harness on every run (agent-run --plugin-dir), not from Claude's plugin cache, which keeps
  # the first copy it installed. Its switch is AGENT_HUB_HARNESS; older files had it as a managed plugin (removed with
  # proj plugin rm = off, while its marketplace stayed).
  tmp="$(jq --arg h "$HARNESS_PLUGIN" --arg m "$HARNESS_MARKET" '
    .env = (.env // {})
    | .env.AGENT_HUB_HARNESS = (.env.AGENT_HUB_HARNESS // (if .enabledPlugins[$h] == true then "1"
        elif (.extraKnownMarketplaces // {} | has($m)) then "0" else "1" end))
    | del(.enabledPlugins[$h], .extraKnownMarketplaces[$m])' "$f")"
  [ "$tmp" = "$(jq . "$f")" ] || printf '%s\n' "$tmp" > "$f"   # in place, see write_settings
  # Plugins with a local source folder load the same way; older files had them as managed plugins.
  local mv=""
  for p in $(jq -r '.enabledPlugins // {} | to_entries[] | select(.value == true) | .key' "$f"); do
    ! inline_plugin "$p" || mv="$mv $p"
  done
  if [ -n "$mv" ]; then
    tmp="$(jq --arg l "$mv" "$PLUGIN_JQ"'($l | split(" ") | map(select(. != ""))) as $l | setplugs(plugs + $l)
      | .enabledPlugins |= with_entries(select(.key as $k | any($l[]; . == $k) | not)) | tidy' "$f")"
    printf '%s\n' "$tmp" > "$f"   # in place, see write_settings
  fi
  p="$(profile_json "$n")" || die "bad settings profile for $1 (proj profile $1 <profile>)"
  # For the hooks (image/hooks), also in proj shell sessions: work log columns and the project folder.
  p="$(printf '%s' "$p" | jq -c --arg n "$n" --arg d "$d" '. + {env: {AGENT_HUB_PROFILE: $n, AGENT_HUB_PROJECT_DIR: $d}}')"
  [ "$p" != "$(jq -c '{permissions, hooks, env: {AGENT_HUB_PROFILE: .env.AGENT_HUB_PROFILE, AGENT_HUB_PROJECT_DIR: .env.AGENT_HUB_PROJECT_DIR}}' "$f")" ] || return 0
  tmp="$(jq --argjson p "$p" '.permissions = $p.permissions | .hooks = $p.hooks | .env += $p.env' "$f")"
  printf '%s\n' "$tmp" > "$f"   # in place, see write_settings
}

# Settings profiles (image/settings): common.json for every project plus one team file, e.g. dev or marketing.
# Deny lists and hooks are joined. Tasks run with bypassPermissions, so only deny rules and hooks have effect.
project_profile() { local p; p="$(project_var "$1" PROFILE 2>/dev/null || true)"; echo "${p:-dev}"; }

profiles() { ls "$REPO_DIR/image/settings" | sed -n 's/\.json$//p' | grep -vx common | tr '\n' ' '; }
valid_profile() { [ "$1" != common ] && valid_name "$1" && [ -f "$REPO_DIR/image/settings/$1.json" ]; }

profile_json() {
  jq -cs '{permissions: {deny: (map(.permissions.deny // []) | add)},
           hooks: (reduce (.[].hooks // {} | to_entries[]) as $e ({}; .[$e.key] += $e.value))}' \
    "$REPO_DIR/image/settings/common.json" "$REPO_DIR/image/settings/$1.json" 2>/dev/null
}

cmd_profile() { # proj profile <name> [profile]
  local name="${1:-}"; require_project "$name"
  if [ -z "${2:-}" ]; then echo "$name: $(project_profile "$name")"; return; fi
  valid_profile "$2" || die "unknown profile: $2 (profiles: $(profiles))"
  set_var "$name" PROFILE "$2"; ensure_settings "$name"
  echo "$name: $2 (from the next task on)"
}

write_settings() { # write_settings <name> <jq args...> (input on stdin, so the args may end with --args)
  local f tmp; f="$(settings_file "$1")"; ensure_settings "$1"; shift
  tmp="$(jq "$@" < "$f")"
  # In place, not mv: a single-file bind mount keeps the old inode, so a replaced file would not reach the container.
  printf '%s\n' "$tmp" > "$f"
}

inline_plugin() { # inline_plugin <plugin@marketplace>: true when it loads from its folder (not harness)
  [ "${1#*@}" != "$HARNESS_MARKET" ] && "$REPO_DIR/image/plugin-dirs" "$PLUGINS_DIR/${1#*@}" "${1%@*}" >/dev/null
}

plugin_on() { # plugin_on <name> <plugin@marketplace>: listed or a managed plugin (harness has its own switch)
  jq -e --arg p "$2" "$PLUGIN_JQ"'any(plugs[]; . == $p) or .enabledPlugins[$p] == true' "$(settings_file "$1")" >/dev/null 2>&1
}

market_dir() { # host folder of a marketplace usable by the project
  if [ "$2" = "$HARNESS_MARKET" ]; then project_var "$1" HARNESS_DIR; else printf '%s/%s' "$PLUGINS_DIR" "$2"; fi
}

cmd_plugin() {
  case "${1:-ls}" in
    source) shift; plugin_source "$@" ;;
    ls) local f; for f in "$HUB"/projects/*.env; do [ -f "$f" ] || continue; plugin_ls "$(basename "$f" .env)"; done ;;
    *)
      local name="$1" sub="${2:-ls}"
      require_project "$name"; shift 2 || shift
      case "$sub" in
        add) plugin_add "$name" "$@" ;;
        rm) plugin_rm "$name" "$@" ;;
        ls) plugin_ls "$name" ;;
        *) die "usage: proj plugin <name> add <plugin@marketplace> [--env KEY=VALUE ...] | rm <plugin@marketplace> | ls" ;;
      esac ;;
  esac
}

plugin_source() { # proj plugin source add <owner/repo|URL> | update [marketplace] | ls
  local d tmp m
  mkdir -p "$PLUGINS_DIR"
  case "${1:-ls}" in
    add)
      [ -n "${2:-}" ] || die "usage: proj plugin source add <owner/repo|URL>"
      tmp="$(mktemp -d "$PLUGINS_DIR/.add.XXXXXX")"
      case "$2" in
        *://*|git@*) host_git clone -q "$2" "$tmp/r" ;;
        */*) gh repo clone "$2" "$tmp/r" -- -q ;;
        *) false ;;
      esac || { rm -rf "$tmp"; die "could not clone $2 (owner/repo or URL)"; }
      m="$(jq -r '.name // empty' "$tmp/r/.claude-plugin/marketplace.json" 2>/dev/null || true)"
      valid_name "$m" || { rm -rf "$tmp"; die "$2 has no .claude-plugin/marketplace.json with a valid name"; }
      [ "$m" != "$HARNESS_MARKET" ] && [ ! -e "$PLUGINS_DIR/$m" ] || { rm -rf "$tmp"; die "marketplace $m already exists (proj plugin source update $m)"; }
      mv "$tmp/r" "$PLUGINS_DIR/$m"; rmdir "$tmp"
      echo "added marketplace $m: $(jq -r '[.plugins[].name] | join(", ")' "$PLUGINS_DIR/$m/.claude-plugin/marketplace.json")"
      echo "turn one on: proj plugin <project> add <plugin>@$m" ;;
    update)
      for d in "$PLUGINS_DIR"/*/; do
        d="${d%/}"; [ -d "$d" ] || continue
        [ -z "${2:-}" ] || [ "$(basename "$d")" = "$2" ] || continue
        echo "== $(basename "$d")"; host_git -C "$d" pull -q --ff-only && git -C "$d" log -1 --format='%h %s'
      done ;;
    ls)
      for d in "$PLUGINS_DIR"/*/; do
        d="${d%/}"; [ -d "$d" ] || continue
        printf '%-24s %s %s  plugins: %s\n' "$(basename "$d")" "$(git -C "$d" log -1 --format=%h)" \
          "$(git -C "$d" remote get-url origin)" "$(jq -r '[.plugins[].name] | join(", ")' "$d/.claude-plugin/marketplace.json")"
      done ;;
    *) die "usage: proj plugin source add <owner/repo|URL> | update [marketplace] | ls" ;;
  esac
}

plugin_add() { # plugin_add <name> <plugin@marketplace> [--env KEY=VALUE ...] (KEY= removes KEY)
  local name="$1" p="${2:-}" m dir envs=()
  case "$p" in ?*@?*) ;; *) die "usage: proj plugin <name> add <plugin@marketplace> [--env KEY=VALUE ...]" ;; esac
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --env) [[ "${2:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || die "--env takes KEY=VALUE"; envs+=("$2"); shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  m="${p#*@}"; dir="$(market_dir "$name" "$m")"
  jq -e --arg n "${p%@*}" 'any(.plugins[]; .name == $n)' "$dir/.claude-plugin/marketplace.json" >/dev/null 2>&1 \
    || die "no plugin ${p%@*} in marketplace $m (proj plugin source ls)"
  local i=0; ! inline_plugin "$p" || i=1
  write_settings "$name" --arg p "$p" --arg m "$m" --arg hp "$HARNESS_PLUGIN" --arg i "$i" "$PLUGIN_JQ"'
    if $p == $hp then .env.AGENT_HUB_HARNESS = "1"
    elif $i == "1" then setplugs(plugs + [$p]) | del(.enabledPlugins[$p]) | tidy
    else .enabledPlugins[$p] = true | .extraKnownMarketplaces[$m] = {source: {source: "directory", path: ("/opt/plugins/" + $m)}} end
    | .env = ((.env // {}) + ($ARGS.positional | map(capture("^(?<k>[^=]+)=(?<v>.*)$") | {(.k): .v}) | add // {})
             | with_entries(select(.value != "")))' --args ${envs[@]+"${envs[@]}"}
  echo "$name: $p on from the next task"
}

plugin_rm() { # plugin_rm <name> <plugin@marketplace>: drops the marketplace too when no other plugin of it is on
  local name="$1" p="${2:-}"
  case "$p" in ?*@?*) ;; *) die "usage: proj plugin <name> rm <plugin@marketplace>" ;; esac
  ensure_settings "$name"
  if [ "$p" = "$HARNESS_PLUGIN" ]; then
    [ "$(jq -r '.env.AGENT_HUB_HARNESS' "$(settings_file "$name")")" != 0 ] || die "$p is not on in $name"
    write_settings "$name" '.env.AGENT_HUB_HARNESS = "0"'
    echo "$name: $p off from the next task"; return
  fi
  plugin_on "$name" "$p" || die "$p is not on in $name"
  write_settings "$name" --arg p "$p" "$PLUGIN_JQ"'setplugs(plugs - [$p]) | del(.enabledPlugins[$p]) | tidy'
  echo "$name: $p off from the next task (env options stay; clear one with add … --env KEY=)"
}

plugin_ls() {
  ensure_settings "$1"
  jq -r --arg n "$1" --arg hp "$HARNESS_PLUGIN" "$PLUGIN_JQ"'(.env // {} | del(.AGENT_HUB_PROFILE, .AGENT_HUB_PROJECT_DIR, .AGENT_HUB_HARNESS, .AGENT_HUB_PLUGINS)) as $e   # set by bin/proj, not plugin options
    | "\($n): \((if .env.AGENT_HUB_HARNESS == "0" then [] else [$hp] end) + plugs + (.enabledPlugins // {} | to_entries | map(select(.value) | .key)) | join(", "))"
    + (if $e == {} then "" else "  env: \($e | to_entries | map("\(.key)=\(.value)") | join(" "))" end)' \
    "$(settings_file "$1")"
  # What the container really loads (agent-run --plugin-dir), which an image older than the settings cannot do.
  local c l; c="$(container "$1")"
  [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = true ] || return 0
  l="$(docker exec "$c" /usr/local/lib/agent-hub/plugin-dirs 2>&1)" \
    || l="nothing: this image cannot load plugins from their checkouts (proj build, then proj up $1)"
  echo "  loads: $(printf '%s' "${l:-nothing}" | tr '\n' ' ')"
  image_stale "$1"
}
