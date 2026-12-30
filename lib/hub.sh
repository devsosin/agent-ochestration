# The main agent on the host.
#
#? This machine
#?   proj hub status | use <alias>               the main agent / switch its account
#?   proj hub init|login|run|install|uninstall   set it up (login, run: --account <alias> for another account)

# Runs `claude remote-control` in $HUB/hub with the operating guide hub/CLAUDE.md and hub/settings.json
# (paths rewritten for WORKSPACE_ROOT / AGENT_HUB_HOME into $HUB/hub-settings.json, outside the hub's working dir).

HUB_LABEL=com.agent-hub.hub
hub_dir() { printf '%s/hub' "$HUB"; }

hub_account() {
  local a="${HUB_ACCOUNT:-${DEFAULT_ACCOUNT:-}}"   # DEFAULT_ACCOUNT: configs from when projects had an account
  [ -n "$a" ] || die "set HUB_ACCOUNT in $HUB/config"
  echo "$a"
}

rule_path() { # permission-rule form of an absolute path: ~/x under $HOME, else //abs
  case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '/%s' "$1" ;; esac
}

hub_settings() { # hub/settings.json with ~/workspace and ~/.agent-hub replaced by the configured paths
  local out="$HUB/hub-settings.json" ws hub
  ws="$(rule_path "$WORKSPACE_ROOT")"; hub="$(rule_path "$HUB")"
  # additionalDirectories takes plain paths; permission rules need the ~/ or // form.
  sed -e "/additionalDirectories/s|~/workspace|$WORKSPACE_ROOT|g" -e "/additionalDirectories/s|~/\.agent-hub|$HUB|g" \
      -e "s|~/workspace|$ws|g" -e "s|~/\.agent-hub|$hub|g" -e "s|@REPO@|$REPO_DIR|g" -e "s|@HUB@|$HUB|g" "$REPO_DIR/hub/settings.json" > "$out"
  echo "$out"
}

hub_ready() { # hub_ready <alias>: that account's host Claude config is logged in (proj hub login --account <alias>)
  jq -e '.oauthAccount' "$HOME/.claude-$1/.claude.json" >/dev/null 2>&1
}

config_set() { # config_set <KEY> <value>: replace one line of $HUB/config
  local f="$HUB/config"; mkdir -p "$HUB"; touch "$f"
  { grep -v "^$1=" "$f" || true; echo "$1=$2"; } > "$f.tmp" && mv "$f.tmp" "$f"
}

hub_claude() { # runs claude with the hub account's own login
  local bin="${CLAUDE_BIN:-$(command -v claude || true)}"
  [ -n "$bin" ] || die "claude CLI not found (install it, or set CLAUDE_BIN)"
  # proj on PATH lets the hub call it by name, which is what hub/settings.json allow rules match.
  PATH="$REPO_DIR/bin:$PATH" CLAUDE_CONFIG_DIR="$HOME/.claude-$(hub_account)" exec "$bin" "$@"
}

cmd_hub() {
  local sub="${1:-status}"; shift || true
  # First-time setup of another account: proj hub login|run --account <alias>
  if [ "${1:-}" = --account ]; then HUB_ACCOUNT="${2:-}"; shift 2; fi
  case "$sub" in
    init)
      mkdir -p "$(hub_dir)"
      ln -sfn "$REPO_DIR/hub/CLAUDE.md" "$(hub_dir)/CLAUDE.md"
      echo "hub dir: $(hub_dir) (account $(hub_account)). next: proj hub login, then proj hub run once" ;;
    login) cd "$(hub_dir)" && hub_claude ;;
    run)
      [ -f "$(hub_dir)/CLAUDE.md" ] || die "run: proj hub init"
      local settings; settings="$(hub_settings)"
      cd "$(hub_dir)"
      hub_claude remote-control --name hub --settings "$settings" ;;
    install) hub_install ;;
    uninstall) uninstall_agent "$HUB_LABEL" ;;
    use)
      local a="${1:-}"
      [ -n "$a" ] || die "usage: proj hub use <alias>"
      hub_ready "$a" || die "account $a is not set up for the hub. On the Mac mini's screen: proj hub login --account $a (log in, trust the folder, /exit), then proj hub run --account $a once (answer y, Ctrl+C), then proj hub use $a"
      config_set HUB_ACCOUNT "$a"
      ! launchctl print "gui/$(id -u)/$HUB_LABEL" >/dev/null 2>&1 || launchctl kickstart -k "gui/$(id -u)/$HUB_LABEL"
      echo "hub now uses account $a ($(usage_line "$a")). Open the hub from that account's Claude app." ;;
    status)
      echo "account  $(hub_account)  $(usage_line "$(hub_account)")"
      launchctl print "gui/$(id -u)/$HUB_LABEL" 2>/dev/null | grep -E '^\s*(state|pid|last exit code) =' || echo "hub service not installed"
      [ ! -f "$(hub_dir)/hub.log" ] || { echo "--- hub.log (tail)"; tail -5 "$(hub_dir)/hub.log"; } ;;
    *) die "usage: proj hub init|login|run|install|uninstall|status|use <alias>" ;;
  esac
}

hub_install() {
  local bin
  [ -f "$(hub_dir)/CLAUDE.md" ] || die "run: proj hub init"
  bin="${CLAUDE_BIN:-$(command -v claude || true)}"
  [ -n "$bin" ] || die "claude CLI not found"
  # remote-control exits after ~10 min without network; KeepAlive restarts it.
  CLAUDE_BIN="$bin" install_agent "$HUB_LABEL" "$(hub_dir)/hub.log" \
    '<key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>30</integer>' \
    "$REPO_DIR/bin/proj" hub run
  echo "hub service installed. proj hub status"
}
