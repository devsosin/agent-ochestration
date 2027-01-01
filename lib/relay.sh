# Relay for project agents: a read-only key per project.
#
#? Project settings
#?   proj relay [<name>... on|off]               read-only Relay access for its agents (on: terminal, user only)

# A read-only key per project (a compose secret) for image/relay and for Codex's MCP server relay (image/ask-codex); the
# server refuses writes. The hub has its own.

relay_token_file() { printf '%s/projects/%s.relay.token' "$HUB" "$1"; }

relay_note() { # relay_note <project>: what its agents are told, nothing while off
  [ -s "$(relay_token_file "$1")" ] || return 0
  printf '%s' " Relay holds the rules and knowledge the user approved for this project. When you need one that the repository and the task do not give, find it with \`relay search <word>\` (short words work best) and open only the section that fits: \`relay <space>/<document>#<section>\`. Development knowledge that holds for several projects is in the space development; names, addresses and figures of this project are in its own space. Before you write any Korean text, read common/writing in Relay (the whole document: \`relay common/writing\`). No result or no answer is no reason to stop. Do not collect suggestions for Relay: only when a document there is wrong or a missing rule cost you real work, say so in one line of the report."
}

relay_space() { # relay_space <project>: its own space, the one of the first document its HUB.md names (others are references); nothing without one (then all its key opens)
  sed -nE 's/^[[:space:]]*([-*][[:space:]]+)?[Rr]elay:[[:space:]]*//p' "$(hub_dir)/projects/$1/HUB.md" 2>/dev/null | tr -d '`\r' | tr ',\t ' '\n\n\n' \
    | sed -nE 's#^([^/]+)/[^/]+$#\1#p' | sed -n 1p || true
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
