# What agents can look up: reference repos, the knowledge MCP server, Relay.
#
#? Project settings
#?   proj ref ls [name] | update [repo]          reference repos (pulled before each task)
#?   proj ref add <name> <owner/repo|URL> | rm <name> <repo>   mount one read-only at /refs/<repo>
#?   proj knowledge <name> on [--max internal|confidential] [--propose] | off | rotate   a project's access
#?   proj knowledge build|up|down|status|update|github-token   the knowledge MCP server
#?   proj relay [<name>... on|off]               read-only Relay access for its agents (on: terminal, user only)

KNOWLEDGE_DIR="$HUB/knowledge"             # server config, its GitHub token, db/ (ETL output, index)
KNOWLEDGE_CTR=knowledge-mcp
KNOWLEDGE_IMAGE=agent-hub:knowledge-mcp

# --- reference repos (proj ref) ------------------------------------------------
# Host clones in $REFS_DIR, separate from project checkouts and kept on their default branch, so pulls never meet
# a task's branch. Each project mounts only the ones it lists (REFS in its env file): repos of one account stay
# out of other accounts' containers. Read-only in the container; the host pulls them before every task run.

refs_file() { printf '%s/projects/%s.refs.yml' "$HUB" "$1"; }

ref_name() { # ref_name <owner/repo | URL>: the repo's last path part without .git
  local n="${1%/}"; n="${n##*/}"; n="${n##*:}"; n="${n%.git}"
  valid_name "$n" && [ "$n" != refs ] && printf '%s' "$n"
}

refs_override() { # refs_override <name>: writes the compose file mounting the project's refs and prints its path (none: nothing)
  local f r lines=""; f="$(refs_file "$1")"
  for r in $(project_var "$1" REFS 2>/dev/null || true); do
    # A missing source would stop compose; the project keeps working without that ref.
    [ -d "$REFS_DIR/$r/.git" ] || { echo "proj: warning: reference repo $r is missing ($(tilde "$REFS_DIR/$r")); not mounted" >&2; continue; }
    lines="$lines      - { type: bind, source: \"$REFS_DIR/$r\", target: /refs/$r, read_only: true }
"
  done
  if [ -z "$lines" ]; then rm -f "$f"; return 0; fi
  printf 'services:\n  agent:\n    volumes:\n%s' "$lines" > "$f"
  printf '%s' "$f"
}

pull_ref() { pull_dir "$REFS_DIR/$1" "reference repo $1" "${2:-}"; }   # pull_ref <repo> [minutes]

refresh_harness() { # refresh_harness <name> <task dir>: pulls the project's harness checkout, records its commit for the task
  local h b a; h="$(project_var "$1" HARNESS_DIR 2>/dev/null || true)"
  [ -d "$h/.git" ] || return 0
  b="$(git -C "$h" rev-parse --short HEAD 2>/dev/null)"
  pull_dir "$h" "harness ($(tilde "$h"))" 5 || true
  a="$(git -C "$h" rev-parse --short HEAD 2>/dev/null)"
  echo "HARNESS=$a" >> "$2/meta"
  [ "$a" = "$b" ] || echo "harness $b → $a"
}

refresh_refs() { # refresh_refs <name>: before a task run; a failed pull never stops the task
  local r
  for r in $(project_var "$1" REFS 2>/dev/null || true); do
    [ ! -d "$REFS_DIR/$r/.git" ] || pull_ref "$r" 5 || true
  done
}

cmd_ref() { # proj ref add <name> <owner/repo|URL> | rm <name> <repo> | ls [name] | update [repo]
  local sub="${1:-ls}"; shift || true
  case "$sub" in
    add|rm) ref_change "$sub" "$@" ;;
    ls) ref_ls "${1:-}" ;;
    update) ref_update "${1:-}" ;;
    *) die "usage: proj ref add <name> <owner/repo|URL> | rm <name> <repo> | ls [name] | update [repo]" ;;
  esac
}

ref_change() { # ref_change add|rm <name> <source|repo>
  local op="$1" name="${2:-}" src="${3:-}" r d refs="" x
  require_project "$name"
  r="$(ref_name "$src")" || die "usage: proj ref $op <name> $([ "$op" = add ] && echo '<owner/repo|URL>' || echo '<repo>')"
  # The mounts change only when the container is recreated, which would kill running tasks.
  [ -z "$(running_tasks "$name")" ] || die "$name has running tasks; recreating its container would kill them. Retry after they finish"
  for x in $(project_var "$name" REFS); do [ "$x" = "$r" ] || refs="${refs:+$refs }$x"; done
  [ "$op" = add ] || [ "$refs" != "$(project_var "$name" REFS)" ] || die "$r is not mounted in $name (proj ref ls $name)"
  d="$REFS_DIR/$r"
  if [ "$op" = add ]; then
    case "$src" in */*|*:*) ;; *) die "proj ref add takes owner/repo or a URL: $src" ;; esac
    if [ -d "$d/.git" ]; then
      # Same folder name from another owner would silently show the wrong code.
      case "$(git -C "$d" remote get-url origin 2>/dev/null)" in
        *"/${src%.git}"|*"/${src%.git}.git"|"${src%.git}"|"${src%.git}.git"|*":${src%.git}"|*":${src%.git}.git") ;;
        *) die "$(tilde "$d") is a clone of $(git -C "$d" remote get-url origin 2>/dev/null || echo '?'), not $src" ;;
      esac
      echo "using the existing clone $(tilde "$d")"
    else
      mkdir -p "$REFS_DIR"; fetch_repo "$d" "$src" ""
    fi
    refs="${refs:+$refs }$r"
  fi
  set_var "$name" REFS "$refs"
  dc "$name" up -d
  if [ "$op" = add ]; then
    echo "$r is mounted read-only at /refs/$r in $name, and updated on the host before each task run."
    echo "Tell its agents in CLAUDE.md, e.g.: Reference repo $r (read-only, default branch): /refs/$r"
  else
    echo "$r unmounted from $name. The clone stays at $(tilde "$d") (proj ref ls shows which projects use it)."
  fi
}

ref_ls() { # ref_ls [name]: the project's refs, or every clone with its last commit and the projects using it
  local d r f users
  if [ -n "${1:-}" ]; then
    require_project "$1"
    for r in $(project_var "$1" REFS); do printf '%-24s /refs/%s  (%s)\n' "$r" "$r" "$(tilde "$REFS_DIR/$r")"; done
    return 0
  fi
  printf '%-24s %-20s %s\n' REPO LAST-COMMIT PROJECTS
  for d in "$REFS_DIR"/*; do
    [ -d "$d/.git" ] || continue
    r="$(basename "$d")"; users=""
    for f in "$HUB"/projects/*.env; do
      [ -f "$f" ] || continue
      case " $(sed -n 's/^REFS=//p' "$f" | head -1) " in *" $r "*) users="${users:+$users }$(basename "$f" .env)" ;; esac
    done
    printf '%-24s %-20s %s\n' "$r" "$(git -C "$d" log -1 --format='%h %cs' 2>/dev/null)" "${users:--}"
  done
}

ref_update() { # ref_update [repo]: pulls one clone or all of them
  local d bad=0
  if [ -n "${1:-}" ]; then
    [ -d "$REFS_DIR/$1/.git" ] || die "no reference repo $1 (proj ref ls)"
    pull_ref "$1" && echo "$1: $(git -C "$REFS_DIR/$1" log -1 --format='%h %s')"
    return
  fi
  for d in "$REFS_DIR"/*; do
    [ -d "$d/.git" ] || continue
    if pull_ref "$(basename "$d")"; then echo "$(basename "$d"): $(git -C "$d" log -1 --format='%h %s')"; else bad=1; fi
  done
  return "$bad"
}

# --- Relay for project agents (proj relay) -------------------------------------
# A read-only key per project (a compose secret) that image/relay uses; the server refuses writes. The hub has its own.

relay_token_file() { printf '%s/projects/%s.relay.token' "$HUB" "$1"; }

relay_note() { # relay_note <project>: what its agents are told, nothing while off
  [ -s "$(relay_token_file "$1")" ] || return 0
  printf '%s' " Relay holds the rules and knowledge the user approved for this project. When you need one that the repository and the task do not give, find it with \`relay search <word>\` (short words work best) and open only the section that fits: \`relay <space>/<document>#<section>\`. No result or no answer is no reason to stop. Do not collect suggestions for Relay: only when a document there is wrong or a missing rule cost you real work, say so in one line of the report."
}

relay_space() { # relay_space <project>: the space its HUB.md names; nothing when there is none or several (then all its key opens)
  sed -nE 's/^[[:space:]]*([-*][[:space:]]+)?[Rr]elay:[[:space:]]*//p' "$(hub_dir)/projects/$1/HUB.md" 2>/dev/null | tr -d '`\r' | tr ',\t ' '\n\n\n' \
    | sed -nE 's#^([^/]+)/[^/]+$#\1#p' | sort -u | awk '{ s = $0 } END { if (NR == 1) print s }' || true
}

relay_check() { # relay_check <key>: the server's status code for it (000 = no answer)
  printf 'Authorization: Bearer %s\n' "$1" | curl -q -s -m 10 --proto =https -o /dev/null -w '%{http_code}' -H @- "$RELAY_URL/api/v1/guide" 2>/dev/null || true
}

cmd_relay() { # proj relay | <name>... on|off
  local op="" n names="" key="" code f
  if [ $# = 0 ]; then
    for f in "$HUB"/projects/*.relay.token; do [ ! -s "$f" ] || basename "$f" .relay.token; done; return
  fi
  for n in "$@"; do [ -z "$op" ] || names="$names $op"; op="$n"; done
  case "$op" in on|off) ;; *) names="" ;; esac
  [ -n "$names" ] || die "usage: proj relay | proj relay <name>... on|off"
  for n in $names; do
    require_project "$n"
    [ -z "$(running_tasks "$n")" ] || die "$n has running tasks; try again when they are done"
  done
  if [ "$op" = on ]; then
    [ -n "$RELAY_URL" ] || die "RELAY_URL is not set in $(tilde "$HUB/config")"
    [ -t 0 ] || [ -n "${RELAY_TEST_STDIN:-}" ] || die "run this in a terminal: it reads the key without echoing it"
    read -rsp "Read-only Relay key for$names: " key || true; echo
    key="$(printf '%s' "$key" | sed -E 's/^[Aa]uthorization: *//; s/^[Bb]earer +//' | tr -d '[:space:]')"
    [ -n "$key" ] || die "empty key"
    # The hub's key may propose changes; it must not reach a container.
    [ ! -r "${RELAY_AUTH_FILE:-}" ] || case "$(cat "$RELAY_AUTH_FILE")" in *"$key"*) die "that is the hub's key; use the read-only one" ;; esac
    code="$(relay_check "$key")"
    case "$code" in
      200) ;;
      401|403) die "Relay refused the key (HTTP $code); nothing stored" ;;
      *) echo "proj: warning: could not check the key (HTTP ${code:-000}); stored anyway" >&2 ;;
    esac
  fi
  for n in $names; do
    f="$(relay_token_file "$n")"
    ( umask 077; [ -f "$f" ] || : > "$f" ); printf '%s' "$key" > "$f"   # in place: the file is mounted
    dc "$n" up -d >/dev/null
    echo "$n: relay $op"; [ "$op" = off ] || image_stale "$n"
  done
}

# --- knowledge MCP (proj knowledge) -------------------------------------------
# One server container (compose/knowledge.yml) reads the knowledge repo, cloned like a reference repo into $REFS_DIR and
# pulled on the host; the server re-indexes by itself when the files change. It joins only the networks of projects with
# knowledge on, so projects stay apart. Each such project has its own token (a compose secret → KNOWLEDGE_TOKEN →
# mcp.json) mapped to its spaces and highest sensitivity in the server's config, which bin/proj writes with hashes only.

knowledge_token_file() { printf '%s/projects/%s.knowledge.token' "$HUB" "$1"; }

knowledge_src() {
  [ -n "${KNOWLEDGE_REPO:-}" ] || die "set KNOWLEDGE_REPO=<owner/repo> in $HUB/config first"
  printf '%s/%s' "$REFS_DIR" "$(ref_name "$KNOWLEDGE_REPO")"
}

knowledge_running() { [ "$(docker inspect -f '{{.State.Running}}' "$KNOWLEDGE_CTR" 2>/dev/null)" = true ]; }

knowledge_projects() { # names of projects with knowledge on
  local f
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    [ -z "$(sed -n 's/^KNOWLEDGE=//p' "$f" | head -1)" ] || basename "$f" .env
  done
}

token_sha256() { # token_sha256 <file>: sha256 hex of the token in the file (without its newline)
  printf '%s' "$(cat "$1")" | shasum -a 256 | cut -d' ' -f1
}

knowledge_config() { # writes the server's config (its own format) from the projects with knowledge on
  local f="$KNOWLEDGE_DIR/mcp.config.json" name clients="" tmp
  mkdir -p "$KNOWLEDGE_DIR"
  for name in $(knowledge_projects); do
    [ -s "$(knowledge_token_file "$name")" ] || continue
    clients="$clients$(jq -nc --arg n "$name" --arg h "$(token_sha256 "$(knowledge_token_file "$name")")" \
      --arg m "$(project_var "$name" KNOWLEDGE)" --arg p "$(project_var "$name" KNOWLEDGE_PROPOSE)" \
      '{name: $n, tokenSha256: $h, spaces: ["ops"], maxSensitivity: $m, propose: ($p == "1")}')
"
  done
  tmp="$(printf '%s' "$clients" | jq -s --arg r "${KNOWLEDGE_REPO:-}" \
    '{bind: "0.0.0.0", port: 8787, proposal: {repo: $r, tokenEnv: "KNOWLEDGE_GITHUB_TOKEN", maxPerHour: 5}, clients: .}')"
  # Hashes only, so it may be world-readable: the server runs as uid 10001, not the host user.
  [ -f "$f" ] || { : > "$f"; chmod 644 "$f"; }
  printf '%s\n' "$tmp" > "$f"   # in place: the container's single-file bind mount keeps the old inode
}

kdc() { # kdc <compose args...>: the knowledge server's compose project
  local src; src="$(knowledge_src)"
  [ -d "$src/.git" ] || die "no knowledge checkout at $(tilde "$src") (proj knowledge build clones it)"
  mkdir -p "$KNOWLEDGE_DIR/db"
  ( umask 077; [ -f "$KNOWLEDGE_DIR/github.token" ] || : > "$KNOWLEDGE_DIR/github.token" )
  knowledge_config
  KNOWLEDGE_SRC="$src" KNOWLEDGE_DIR="$KNOWLEDGE_DIR" \
    docker compose -p agent-hub-knowledge -f "$REPO_DIR/compose/knowledge.yml" "$@"
}

knowledge_attach() { # knowledge_attach <name>: server on the project's network when knowledge is on there, off otherwise
  local net; net="$(compose_name "$1")_default"
  knowledge_running || return 0
  if [ -n "$(project_var "$1" KNOWLEDGE 2>/dev/null || true)" ]; then
    docker network connect "$net" "$KNOWLEDGE_CTR" >/dev/null 2>&1 || true   # already connected, or the project is down
  else
    docker network disconnect "$net" "$KNOWLEDGE_CTR" >/dev/null 2>&1 || true
  fi
}

knowledge_up() { # starts the server (when a project has knowledge on) and joins it to those projects
  local name
  [ -n "$(knowledge_projects)" ] || die "no project has knowledge on yet (proj knowledge <name> on); the server needs at least one client"
  kdc up -d >/dev/null 2>&1 || kdc up -d   # second run shows compose's error
  for name in $(knowledge_projects); do knowledge_attach "$name"; done
}

knowledge_ready() { # knowledge_ready <name>: before a task run; problems only warn, the task still runs
  local src
  [ -n "$(project_var "$1" KNOWLEDGE 2>/dev/null || true)" ] || return 0
  src="$(knowledge_src 2>/dev/null)" && [ -d "$src/.git" ] || { echo "proj: warning: knowledge is on for $1 but there is no checkout (proj knowledge build)" >&2; return 0; }
  pull_ref "$(basename "$src")" 5 || true   # the server re-indexes on its next request when files under spaces/ changed
  if ! knowledge_running; then
    (knowledge_up) >/dev/null 2>&1 || echo "proj: warning: knowledge server did not start (proj knowledge status)" >&2   # die must not end the task
  fi
  knowledge_attach "$1"
}

knowledge_apply() { # knowledge_apply <name>: config and connections after on/off/rotate
  knowledge_config
  if knowledge_running; then
    if [ -n "$(knowledge_projects)" ]; then docker restart "$KNOWLEDGE_CTR" >/dev/null; else kdc down >/dev/null 2>&1; fi
  elif [ -n "$(knowledge_projects)" ] && docker image inspect "$KNOWLEDGE_IMAGE" >/dev/null 2>&1; then
    (knowledge_up) >/dev/null || echo "proj: warning: knowledge server did not start (proj knowledge up)" >&2
  fi
  knowledge_attach "$1"
}

knowledge_set() { # knowledge_set <name> on|off|rotate [--max internal|confidential] [--propose]
  local name="$1" op="$2" max=internal propose="" f
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --max) max="${2:-}"; shift 2 ;;
      --propose) propose=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
  case "$max" in internal|confidential) ;; *) die "--max takes internal or confidential" ;; esac
  knowledge_src >/dev/null
  # A rotated or revoked token stops working for runs that already hold it.
  [ -z "$(running_tasks "$name")" ] || die "$name has running tasks; retry after they finish"
  f="$(knowledge_token_file "$name")"
  case "$op" in
    on)
      set_var "$name" KNOWLEDGE "$max"; set_var "$name" KNOWLEDGE_PROPOSE "$propose"
      [ -s "$f" ] || op=rotate ;;
    off) set_var "$name" KNOWLEDGE ""; set_var "$name" KNOWLEDGE_PROPOSE ""; : > "$f" ;;
    rotate) [ -n "$(project_var "$name" KNOWLEDGE)" ] || die "knowledge is off for $name" ;;
  esac
  # In place: the project container's secret is a bind mount of this file, so the next run reads the new token.
  if [ "$op" = rotate ]; then ( umask 077; [ -f "$f" ] || : > "$f" ); openssl rand -hex 24 > "$f"; fi
  knowledge_apply "$name"
  case "$op" in
    off) echo "$name: knowledge off (token revoked)" ;;
    *) echo "$name: knowledge $(project_var "$name" KNOWLEDGE)$([ -z "$(project_var "$name" KNOWLEDGE_PROPOSE)" ] || echo ', may propose updates') — from the next task" ;;
  esac
}

knowledge_status() {
  local name state health=""
  state="$(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$KNOWLEDGE_CTR" 2>/dev/null)" || state=absent
  # /healthz: index build time, fact count, rebuild_error when new files failed validation (the old index still serves).
  ! knowledge_running || health="$(docker exec "$KNOWLEDGE_CTR" node -e "fetch('http://127.0.0.1:8787/healthz').then(r => r.text()).then(t => console.log(t), () => {})" 2>/dev/null || true)"
  echo "server: $state (repo ${KNOWLEDGE_REPO:-not set}, checkout $(git -C "$(knowledge_src 2>/dev/null || echo /nonexistent)" log -1 --format='%h %cs' 2>/dev/null || echo none))"
  [ -z "$health" ] || echo "index: $health"
  printf '%-24s %-13s %s\n' PROJECT SENSITIVITY PROPOSE
  for name in $(knowledge_projects); do
    printf '%-24s %-13s %s\n' "$name" "$(project_var "$name" KNOWLEDGE)" "$([ -n "$(project_var "$name" KNOWLEDGE_PROPOSE)" ] && echo yes || echo no)"
  done
}

knowledge_build() { # clones the knowledge repo when missing, then builds the server image from its Dockerfile
  local src df; src="$(knowledge_src)"
  [ -d "$src/.git" ] || { mkdir -p "$REFS_DIR"; fetch_repo "$src" "$KNOWLEDGE_REPO" ""; }
  df="${KNOWLEDGE_DOCKERFILE:-$src/Dockerfile}"
  [ -f "$df" ] || die "no Dockerfile at $(tilde "$df") (the knowledge repo provides it; KNOWLEDGE_DOCKERFILE overrides)"
  docker build -t "$KNOWLEDGE_IMAGE" -f "$df" "$src"
}

knowledge_github_token() { # stores the server's GitHub token (propose_update): one repo, contents + pull requests write
  local t
  [ -t 0 ] || die "run this in a terminal: it reads the token without echoing it"
  read -rsp "GitHub token for ${KNOWLEDGE_REPO:-the knowledge repo} (contents + pull requests write on that repo only): " t; echo
  [ -n "$t" ] || die "empty token"
  mkdir -p "$KNOWLEDGE_DIR"; ( umask 077; [ -f "$KNOWLEDGE_DIR/github.token" ] || : > "$KNOWLEDGE_DIR/github.token" )
  printf '%s\n' "$t" > "$KNOWLEDGE_DIR/github.token"
  if knowledge_running; then docker restart "$KNOWLEDGE_CTR" >/dev/null; fi
  echo "stored in $(tilde "$KNOWLEDGE_DIR/github.token")"
}

cmd_knowledge() { # proj knowledge build|up|down|status|update|github-token | <name> on [--max …] [--propose] | off | rotate
  case "${1:-status}" in
    build) knowledge_build ;;
    up) knowledge_up; knowledge_status ;;
    down) kdc down ;;
    status) knowledge_status ;;
    update)   # the server re-indexes on its next request
      local src; src="$(knowledge_src)"
      pull_ref "$(basename "$src")" && echo "$(basename "$src"): $(git -C "$src" log -1 --format='%h %s')" ;;
    github-token) knowledge_github_token ;;
    *)
      local name="$1"; require_project "$name"
      case "${2:-}" in
        on|off|rotate) knowledge_set "$@" ;;
        *) die "usage: proj knowledge build|up|down|status|update|github-token | <name> on [--max internal|confidential] [--propose] | off | rotate" ;;
      esac ;;
  esac
}
