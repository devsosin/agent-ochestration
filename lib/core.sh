# Shared by the other files: names and paths, compose, git, launchd. No commands.

die() { echo "proj: $*" >&2; exit 1; }

# Host git for GitHub over https with the host's gh login, also on machines without `gh auth setup-git`: gh repo clone
# passes its token only to the clone itself, so later pulls would ask for a username (and fail, prompts being off).
host_git() {
  local gh; gh="$(command -v gh || true)"
  if [ -n "$gh" ]; then git -c "credential.https://github.com.helper=!$gh auth git-credential" "$@"; else git "$@"; fi
}

tilde() { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }  # for display only
valid_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$ ]]; }

# Compose project names allow only lowercase letters, digits, '-' and '_'.
compose_name() { printf 'proj-%s' "$(printf '%s' "$1" | tr 'A-Z.' 'a-z-')"; }

container() { printf '%s-agent-1' "$(compose_name "$1")"; }
env_file() { printf '%s/projects/%s.env' "$HUB" "$1"; }

require_project() {
  valid_name "$1" || die "invalid project name: $1"
  [ -f "$(env_file "$1")" ] || die "unknown project: $1 (proj ls)"
}

project_var() { # project_var <name> <KEY>
  sed -n "s/^$2=//p" "$(env_file "$1")" | head -1
}

shared_volume() { # shared_volume <volume> <image> <what a read-only one means>: a volume of all projects, writable for every container's user
  ! docker volume inspect "$1" >/dev/null 2>&1 || return 0
  docker volume create "$1" >/dev/null
  # An older image may have no such folder to copy the ownership from.
  docker run --rm --network none -u root --entrypoint chmod -v "$1:/shared" "$2" 1777 /shared >/dev/null \
    || echo "warning: volume $1 is not writable; $3" >&2
}

dc() { # dc <name> <compose args...>
  local name="$1"; shift
  ensure_settings "$name"; mkdir -p "$PLUGINS_DIR"   # missing bind sources would become empty directories
  # Claude Code's session files (bind-mounted ~/.claude/projects) for transcript.md; made here so Docker does not create it.
  export SESSIONS_DIR="$HUB/sessions/$name"; mkdir -p "$SESSIONS_DIR"
  # All Codex logins (proj helper) and the GitHub token are the same in every project.
  export CODEX_LOGINS_DIR="$HUB/helpers/codex" GITHUB_DIR; GITHUB_DIR="$(github_dir)"
  ( umask 077; mkdir -p "$CODEX_LOGINS_DIR" )
  case " $* " in *" up "*)
    github_ready
    if grep -qE '^(CONTAINER_)?ACCOUNT(_DIR)?=' "$(env_file "$name")"; then   # from when a project had an account
      grep -vE '^(CONTAINER_)?ACCOUNT(_DIR)?=' "$(env_file "$name")" > "$(env_file "$name").tmp"; mv "$(env_file "$name").tmp" "$(env_file "$name")"
    fi
    shared_volume "$SLOTS_VOLUME" "$(project_var "$name" IMAGE)" "builds and tests will not wait for each other"
    shared_volume "$BROWSERS_VOLUME" "$(project_var "$name" IMAGE)" "repos cannot keep their Playwright browsers" ;;
  esac
  local refs build rc=0; build="$(build_override "$name")"   # build folders on volumes (proj build-dir), if any
  refs="$(refs_override "$name")"   # read-only reference repos (proj ref), if any
  # The Relay secret must exist even while Relay is off (empty key); a project without a key does not get the address either.
  local rurl="" rkey; rkey="$(relay_token_file "$name")"
  ( umask 077; [ -f "$rkey" ] || : > "$rkey" ); [ ! -s "$rkey" ] || rurl="$RELAY_URL"
  # Shell env beats --env-file, so projects made before these variables existed get them too.
  MANAGED_SETTINGS="$(settings_file "$name")" PLUGINS_DIR="$PLUGINS_DIR" RELAY_URL="$rurl" RELAY_TOKEN_FILE="$rkey" \
    docker compose -p "$(compose_name "$name")" --env-file "$(env_file "$name")" -f "$COMPOSE_FILE" ${refs:+-f "$refs"} ${build:+-f "$build"} "$@" || rc=$?
  case "$rc $* " in "0 up "*) build_owner "$name" ;; esac
  return "$rc"
}

# Containers, volumes, networks the project's agent made through its Docker proxy (dockerproxy/server.py).
label_filter() { printf 'label=agent-hub.project=%s' "$1"; }

stop_started() { # stop_started <name>: stops the project's own containers (not its agent/proxy)
  local ids; ids="$(docker ps -q --filter "$(label_filter "$1")")"
  [ -z "$ids" ] || docker stop $ids >/dev/null
}

rm_started() { # rm_started <name>: deletes everything carrying the project label (user decision: re-creatable)
  local f ids; f="$(label_filter "$1")"
  ids="$(docker ps -aq --filter "$f")"; [ -z "$ids" ] || docker rm -f -v $ids >/dev/null
  ids="$(docker network ls -q --filter "$f")"; [ -z "$ids" ] || docker network rm $ids >/dev/null
  ids="$(docker volume ls -q --filter "$f")"; [ -z "$ids" ] || docker volume rm $ids >/dev/null
}

# A container from when a project had an account of its own: one Codex login at ~/.codex, that account's tokens.
container_old() { docker inspect -f '{{range .Mounts}}{{println .Destination}}{{end}}' "$(container "$1")" 2>/dev/null | grep -x /home/node/.codex >/dev/null; }

container_ready() { # refuses (exit 75) when the container must be re-created first but tasks run in it
  ! container_old "$1" || [ -z "$(running_tasks "$1")" ] \
    || busy "$1's container is from before accounts were chosen per task; it is re-created once its running tasks have ended (proj status $1)"
}

ensure_up() {
  container_ready "$1"
  ! container_old "$1" && [ "$(docker inspect -f '{{.State.Running}}' "$(container "$1")" 2>/dev/null)" = true ] || dc "$1" up -d --quiet-pull >/dev/null
}

is_repo() { # true only for the top of a git checkout (not a folder inside one); false for a missing folder
  [ -d "$1" ] && [ "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$1" && pwd -P)" ]
}

ws_repos() { # repo folders of a workspace, space-separated
  local r out=""
  for r in "$1"/*/; do r="${r%/}"; ! is_repo "$r" || out="$out${out:+ }$(basename "$r")"; done
  echo "${out:-none}"
}

set_var() { # set_var <name> <KEY> <value>: replace one line of the project's env file
  local f; f="$(env_file "$1")"
  { grep -v "^$2=" "$f" || true; echo "$2=$3"; } > "$f.tmp" && mv "$f.tmp" "$f"
}

# Host git over the network: never prompts, gives up on a stalled transfer.
# shortcut: no timeout on connecting (macOS has no timeout(1)); add one if a dead remote ever hangs task starts.
net_git() { GIT_TERMINAL_PROMPT=0 GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=20 host_git "$@"; }

pull_dir() { # pull_dir <checkout> <label> [minutes]: fast-forwards; warns instead of prompting.
  # With minutes, skips a checkout pulled that recently (tasks starting together share one pull).
  local stamp="$1/.git/agent-hub-pulled"
  [ -z "${3:-}" ] || [ -z "$(find "$stamp" -mmin -"$3" 2>/dev/null)" ] || return 0
  net_git -C "$1" pull -q --ff-only >&2 2>&1 \
    || { echo "proj: warning: could not update $2; using it as is" >&2; return 1; }
  touch "$stamp" 2>/dev/null || true
}

agent_plist() { printf '%s/Library/LaunchAgents/%s.plist' "$HOME" "$1"; }

install_agent() { # install_agent <label> <log> <schedule plist keys> <program args...>
  local label="$1" log="$2" sched="$3" plist args="" a
  shift 3
  plist="$(agent_plist "$label")"
  for a in "$@"; do args="$args<string>$a</string>"; done
  mkdir -p "$(dirname "$plist")" "$(dirname "$log")"
  cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>$args</array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key><string>$REPO_DIR/bin:${CLAUDE_BIN:+$(dirname "$CLAUDE_BIN"):}/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>AGENT_HUB_HOME</key><string>$HUB</string>
    <key>CLAUDE_BIN</key><string>${CLAUDE_BIN:-}</string>
  </dict>
  $sched
  <key>StandardOutPath</key><string>$log</string>
  <key>StandardErrorPath</key><string>$log</string>
</dict>
</plist>
EOF
  plutil -lint -s "$plist"
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist"
}

uninstall_agent() {
  launchctl bootout "gui/$(id -u)/$1" 2>/dev/null || true
  rm -f "$(agent_plist "$1")"; echo "$1 removed"
}

default_branch() { # origin's default branch, else main, else the current branch
  local b
  b="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"
  if [ -n "$b" ] && git -C "$1" rev-parse -q --verify "refs/heads/${b#origin/}" >/dev/null; then echo "${b#origin/}"; return; fi
  if git -C "$1" rev-parse -q --verify refs/heads/main >/dev/null; then echo main; return; fi
  git -C "$1" rev-parse --abbrev-ref HEAD
}

sync_origin() { # sync_origin <repo>: fetches origin and re-reads its default branch (origin/HEAD is only set at clone),
  # creating that branch locally when missing. A repo without origin is left alone; a failed fetch only warns.
  local b
  git -C "$1" remote get-url origin >/dev/null 2>&1 || return 0
  { net_git -C "$1" fetch -q origin && net_git -C "$1" remote set-head origin --auto >/dev/null; } >&2 2>&1 \
    || { echo "proj: warning: could not fetch $(tilde "$1"); branching from the local default branch" >&2; return 0; }
  b="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)"; b="${b#origin/}"
  [ -z "$b" ] || git -C "$1" rev-parse -q --verify "refs/heads/$b" >/dev/null \
    || git -C "$1" branch -q --track "$b" "origin/$b" >/dev/null 2>&1 || true
}
