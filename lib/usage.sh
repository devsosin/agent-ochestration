# Usage limits, the model of a project, stopping idle containers.
#
#? Project settings
#?   proj model <name> [model|-]                 model of all its tasks (- = default); one task: proj task --model
#?   proj model <name> --codex [model|-] [--effort <level>|-]   the same for its Codex tasks and proj ask
#? Accounts and usage
#?   proj usage [--refresh]                      5h / 7d limits per Claude account, plan limits per Codex account
#? This machine
#?   proj idle [hours] | install [hours] | uninstall   stop idle containers (default 3h)

# Usage comes from the rate_limit_event lines claude writes into task logs, so it is
# as fresh as the account's last task. Windows whose reset time has passed count as 0.

usage_source() { # newest file holding the account's rate-limit data (task log or probe); prints "<mtime> <path>"
  # One awk over all task records and one stat, not a few processes per task: proj usage lists every account.
  # A task counts for the account of its last run (ACCOUNT is appended per run); Codex tasks log no Claude limits.
  { awk -F= -v a="$1" '
      function out() { if (prev != "" && acc == a && ag != "codex") { sub(/meta$/, "log.jsonl", prev); print prev } }
      FNR == 1 { out(); acc = ""; ag = "" }
      { prev = FILENAME }
      $1 == "ACCOUNT" { acc = $2 }
      $1 == "AGENT" { ag = $2 }
      END { out() }' "$HUB"/tasks/*/*/meta 2>/dev/null || true
    echo "$HUB/usage/$1.jsonl"; } \
    | while IFS= read -r f; do [ ! -s "$f" ] || printf '%s\0' "$f"; done \
    | xargs -0 stat -f '%m %N' 2>/dev/null | sort -rn \
    | while read -r m f; do [ -z "$(usage_event "$f")" ] || { echo "$m $f"; break; }; done || true   # no file: no output, not an error
}

# env LC_ALL=C, never LC_ALL=C alone, here and everywhere in lib/: Homebrew's bash changes its own locale for the latter, and
# in a pipeline that runs macOS libraries in a forked process, which crashes (Segmentation fault: 11, output lost).
usage_event() { # usage_event <log>: its last rate-limit event of the account the task runs on now (see usage_switch)
  env LC_ALL=C awk '/^\{"type":"agent-hub","account":/ { e = "" } /"rate_limit_event"/ { e = $0 } END { if (e != "") print e }' "$1"
}

usage_switch() { # usage_switch <task dir> <old alias> <new alias>: a task goes on with another account. Its log so far holds
  # the old one's limits: keep them as that account's data and mark where the new account starts.
  local log="$1/log.jsonl" f="$HUB/usage/$2.jsonl" e
  [ -s "$log" ] || return 0
  e="$(usage_event "$log")"
  if [ -n "$e" ] && { [ ! -s "$f" ] || [ "$log" -nt "$f" ]; }; then
    mkdir -p "$HUB/usage"; printf '%s\n' "$e" > "$f"; touch -r "$log" "$f"
  fi
  printf '{"type":"agent-hub","account":"%s"}\n' "$3" >> "$log"
}

usage_probe() { # one minimal request (no tools, tiny prompt, Haiku: ~900 tokens) just to read the account's limits
  local bin; bin="${CLAUDE_BIN:-$(command -v claude || true)}"
  [ -n "$bin" ] && [ -s "$(account_dir "$1")/claude.token" ] || return 0
  mkdir -p "$HUB/usage"
  (cd /tmp && CLAUDE_CODE_OAUTH_TOKEN="$(cat "$(account_dir "$1")/claude.token")" ANTHROPIC_API_KEY= \
    "$bin" -p --tools "" --system-prompt "Reply with ok." --strict-mcp-config --setting-sources "" \
      --no-session-persistence --model claude-haiku-5-5 --output-format stream-json --verbose "ok" </dev/null 2>/dev/null) \
    | grep '"rate_limit_event"' | tail -1 > "$HUB/usage/$1.jsonl.tmp" || true
  if [ -s "$HUB/usage/$1.jsonl.tmp" ]; then mv "$HUB/usage/$1.jsonl.tmp" "$HUB/usage/$1.jsonl"; else rm -f "$HUB/usage/$1.jsonl.tmp"; fi
}

helper_usage_file() { printf '%s/usage/helpers/%s.%s.jsonl' "$HUB" "$1" "$2"; }   # helper_usage_file <tool> <name>

helper_usage_refresh() { # helper_usage_refresh <tool> <name>: the helper account's plan limits (image/agent-usage, no model call)
  local t="$1" h="$2" f img=agent-hub:base err
  f="$(helper_usage_file "$t" "$h")"; mkdir -p "$(dirname "$f")"
  [ "$(helper_state "$t" "$h")" = yes ] || { rm -f "$f"; return 0; }
  # A throwaway container with only this login, like proj helper login.
  if docker image inspect "$img" >/dev/null 2>&1; then
    docker run --rm -v "$(helper_dir "$t" "$h"):/home/node/.$t" "$img" agent-usage "$t" > "$f.tmp" 2> "$f.err" || true
  else
    echo "no $img image" > "$f.err"
  fi
  # Keep only the tool's JSON line; anything else (no agent-usage in an old image, docker errors) becomes an error line.
  grep -E '^\{.*"tool":"'"$t"'"' "$f.tmp" > "$f.line" 2>/dev/null || true
  if [ -s "$f.line" ]; then mv "$f.line" "$f"; else
    err="$({ grep -hv '^[[:space:]]*$' "$f.err" "$f.tmp" 2>/dev/null || true; } | tail -1 | cut -c1-200)"
    jq -nc --arg t "$t" --arg e "agent-usage failed: ${err:-no output} (proj build, then proj usage --refresh)" --argjson now "$(date +%s)" \
      '{tool: $t, checked_at: $now, plan: null, windows: [], error: $e}' > "$f"
  fi
  rm -f "$f.tmp" "$f.err" "$f.line"
}

helper_usage_line() { # helper_usage_line <tool> <name>: "(plus)  5h 12% (until …)  7d 40%  [checked …]" from the last refresh
  local f; f="$(helper_usage_file "$1" "$2")"
  if [ ! -s "$f" ]; then
    [ "$(helper_state "$1" "$2")" = no ] || echo "not checked yet (proj usage --refresh)"
    return 0
  fi
  # Windows past their reset count as 0, like Claude's.
  jq -r --argjson now "$(date +%s)" '
    def t: localtime | strftime("%m/%d %H:%M");
    (if .plan then "(\(.plan))  " else "" end)
    + (if .error then "error: \(.error)" else
        ([.windows[] | select(.resets_at == null or .resets_at > $now)] | .[:3]
         | map("\(.name) \(.used * 100 | round)%" + (if .used > 0 and .resets_at then " (until \(.resets_at | t))" else "" end))
         | if length == 0 then "0%" else join("  ") end)
      end)
    + "  [checked \(.checked_at | t)]"' "$f" 2>/dev/null | head -1 || true
}

helper_usage_fresh() { # helper_usage_fresh <tool> <name>: its limits were read less than USAGE_STALE ago
  local f; f="$(helper_usage_file "$1" "$2")"
  [ -s "$f" ] && [ $(( $(date +%s) - $(stat -f %m "$f") )) -lt "$USAGE_STALE" ]
}

helper_usage_ok() { # helper_usage_ok <tool> <name>: dies when a window is at or over USAGE_MAX; refreshes data older than USAGE_STALE
  local f u; f="$(helper_usage_file "$1" "$2")"
  helper_usage_fresh "$1" "$2" || helper_usage_refresh "$1" "$2"
  [ -s "$f" ] || return 0
  u="$(jq -r --argjson now "$(date +%s)" --argjson max "$USAGE_MAX" \
    '[.windows[] | select(.used >= $max and (.resets_at == null or .resets_at > $now))] | first
     | if . then "\(.name) \(.used * 100 | round)%" + (if .resets_at then " until \(.resets_at | localtime | strftime("%m/%d %H:%M"))" else "" end) else empty end' "$f" 2>/dev/null || true)"
  [ -z "$u" ] || die "$1 account $2 is at $u (USAGE_MAX=$USAGE_MAX). Other accounts: proj helper ls, or wait"
}

usage_windows() { # usage_windows <alias> -> lines "five_hour 0.81 <resetsAt> allowed"
  local newest
  newest="$(usage_source "$1")"; newest="${newest#* }"
  [ -n "$newest" ] || return 0
  usage_event "$newest" | jq -r --argjson now "$(date +%s)" '
    .rate_limit_info.unifiedWindows // {} | to_entries[]
    | "\(.key) \(if .value.resetsAt < $now then 0 else .value.utilization end) \(.value.resetsAt) \(if .value.resetsAt < $now then "allowed" else .value.status end)"'
}

usage_line() {
  local w u r st out=""
  while read -r w u r st; do
    [ -n "$w" ] || continue
    out="$out$(printf '%s %s%%' "$(echo "$w" | sed 's/five_hour/5h/;s/seven_day/7d/')" "$(awk -v u="$u" 'BEGIN{printf "%d", u*100}')")"
    [ "$u" = 0 ] || out="$out (until $(date -r "$r" '+%m/%d %H:%M'))"
    [ "$st" = allowed ] || out="$out [$st]"
    out="$out  "
  done <<EOF
$(usage_windows "$1")
EOF
  echo "${out:-usage: no data yet}"
}

usage_fresh() { # usage_fresh <account>: its limits were read less than USAGE_STALE ago
  local src; src="$(usage_source "$1")"
  [ -n "$src" ] && [ $(( $(date +%s) - ${src%% *} )) -lt "$USAGE_STALE" ]
}

account_lines() { # Claude accounts and their limits
  local d a
  for d in "$HUB"/accounts/*/; do
    [ -d "$d" ] || continue
    a="$(basename "$d")"
    printf '  %-12s %s%s\n' "$a" "$(if [ -s "$d/claude.token" ]; then short_usage "$a"; else echo "no token (proj account add $a)"; fi)" \
      "$([ "$a" != "${HUB_ACCOUNT:-}" ] || echo '  (hub)')"
  done
}

helper_lines() { # helper_lines <tool>: the same for helper accounts
  local h
  for h in $(helper_names "$1"); do
    printf '  %-12s %s%s\n' "$h" "$(helper_usage_line "$1" "$h")" \
      "$([ "$(helper_state "$1" "$h")" = yes ] || echo "not logged in (proj helper login $1 $h)")"
  done
}

cmd_usage() { # proj usage [--refresh]
  local d t h
  if [ "${1:-}" = --refresh ]; then
    # All at once: each writes only its own file (usage/<alias>.jsonl, usage/helpers/<tool>.<name>.jsonl).
    mkdir -p "$HUB/usage/helpers"
    for d in "$HUB"/accounts/*/; do [ ! -d "$d" ] || usage_probe "$(basename "$d")" & done
    for t in $HELPER_TOOLS; do for h in $(helper_names "$t"); do helper_usage_refresh "$t" "$h" & done; done
    wait
  fi
  echo "claude"; account_lines
  for t in $HELPER_TOOLS; do [ -z "$(helper_names "$t")" ] || { echo "$t"; helper_lines "$t"; }; done
}

cmd_model() { # proj model <project> [--codex] [model | -]: read at each launch, no restart needed
  require_project "${1:-}"
  if [ "${2:-}" = --codex ]; then
    local name="$1" m e use="usage: proj model <name> --codex [<model>|-] [--effort <level>|-]"; shift 2
    while [ $# -gt 0 ]; do
      case "$1" in
        --effort) [ "${2:-}" = - ] || valid_effort "${2:-}"; set_var "$name" CODEX_EFFORT "${2#-}"; shift 2 ;;
        --*) die "$use" ;;
        *) [ "$1" = - ] || valid_codex_model "$1"; set_var "$name" CODEX_MODEL "${1#-}"; shift ;;
      esac
    done
    m="$(project_var "$name" CODEX_MODEL)"; e="$(project_var "$name" CODEX_EFFORT)"
    echo "$name codex model: ${m:-default}, effort: ${e:-default}"; return
  fi
  if [ -z "${2:-}" ]; then echo "${1}: $(project_var "$1" MODEL || true)"; return; fi
  set_var "$1" MODEL "$([ "$2" = - ] || echo "$2")"
  echo "$1 model: $([ "$2" = - ] && echo default || echo "$2")"
}

last_activity() { # newest of: task file change, container start (epoch seconds)
  local t s
  t="$(find "$HUB/tasks/$1" -type f -exec stat -f %m {} + 2>/dev/null | sort -n | tail -1)"
  s="$(docker inspect -f '{{.State.StartedAt}}' "$(container "$1")" 2>/dev/null)"
  s="$(date -j -u -f '%Y-%m-%dT%H:%M:%S' "${s%%.*}" +%s 2>/dev/null || echo 0)"
  echo "${t:-0} $s" | tr ' ' '\n' | sort -n | tail -1
}

idle_stop() { # stops running containers with no task, no shell, and no activity for <hours>
  local hours="$1" f name c idle busy
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    name="$(basename "$f" .env)"; c="$(container "$name")"
    [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = true ] || continue
    [ -z "$(running_tasks "$name")" ] || continue
    # Anything besides init and the keep-alive sleep means someone is using it (proj shell, a command).
    # (`docker top -o comm` fails on OrbStack, so ask ps inside the container; `ps` is this check itself.)
    busy="$(docker exec "$c" ps -eo comm= 2>/dev/null | grep -cvxE 'docker-init|tini|sleep|ps' || true)"
    [ "$busy" = 0 ] || continue
    idle=$(( $(date +%s) - $(last_activity "$name") ))
    if [ "$idle" -ge $(( hours * 3600 )) ]; then
      # Containers the agent started (test DBs, dev servers) are not activity; they stop with it.
      stop_started "$name" 2>/dev/null || true
      dc "$name" stop >/dev/null 2>&1 && echo "$(date '+%F %T') stopped $name (idle $(( idle / 60 )) min)"
    fi
  done
  return 0
}

cmd_idle() { # proj idle [hours] | install [hours] | uninstall
  case "${1:-}" in
    install)
      install_agent com.agent-hub.idle "$HUB/idle.log" '<key>StartInterval</key><integer>1800</integer>' \
        "$REPO_DIR/bin/proj" idle "${2:-$IDLE_HOURS}"
      echo "every 30 min: stop containers idle for ${2:-$IDLE_HOURS}h. log: $HUB/idle.log" ;;
    uninstall) uninstall_agent com.agent-hub.idle ;;
    *) idle_stop "${1:-$IDLE_HOURS}"; clean_auto; browsers_clean; builds_clean; usage_history 1000; queue_clean; queue_kick ;;
  esac
}
