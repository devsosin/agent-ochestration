# Claude accounts and helper (Codex) accounts.
#
#? Accounts and usage
#?   proj account ls | add <alias>               Claude and GitHub tokens (add: terminal, user only)
#?   proj account use <name> <alias>             switch a project (running tasks keep theirs); one task: proj task --account
#?   proj account login <alias> codex|status     shortcut: proj helper login + use for that account
#?   proj helper ls                              Codex (ChatGPT) accounts and who uses them
#?   proj helper use <alias> codex <name>|-      Codex account of a Claude account's projects (shareable)
#?   proj helper login|logout|rm codex <name>    sign in / sign out / delete (terminal, user only)

# --- accounts -----------------------------------------------------------------

account_dir() { printf '%s/accounts/%s' "$HUB" "$1"; }

cmd_account() {
  local sub="${1:-ls}"; shift || true
  case "$sub" in
    add) account_add "$@" ;;
    ls) account_ls ;;
    use) account_use "$@" ;;
    login) account_login "$@" ;;
    *) die "usage: proj account add <alias> | ls | use <project> <alias> | login <alias> codex|status" ;;
  esac
}

account_add() {
  local alias="${1:-}" dir tok gh name email ans
  valid_name "$alias" || die "usage: proj account add <alias>"
  dir="$(account_dir "$alias")"
  if [ -d "$dir" ]; then
    read -rp "account '$alias' exists. replace its tokens? [y/N] " ans
    [ "$ans" = y ] || exit 0
  fi
  umask 077
  mkdir -p "$dir"
  echo "Claude token: run 'claude setup-token' while signed in to this account, then paste it here."
  # The token prints wrapped over two lines and a pasted newline ends `read`, so Enter reads the clipboard instead.
  read -rsp "Claude token (paste, or just Enter to use the clipboard): " tok; echo
  [ -n "$tok" ] || tok="$(pbpaste 2>/dev/null | tr -d '[:space:]')"
  [ -n "$tok" ] || die "empty token"
  # A wrapped token pasted as two lines arrives cut at the newline; refuse instead of saving half.
  case "$tok" in sk-ant-*) ;; *) die "token must start with sk-ant- (paste it as one line; nothing saved)" ;; esac
  if command -v claude >/dev/null; then
    echo "checking the token with one tiny request..."
    (cd /tmp && CLAUDE_CODE_OAUTH_TOKEN="$tok" ANTHROPIC_API_KEY= claude -p --max-turns 1 "Reply with exactly: ok" </dev/null >/dev/null 2>&1) \
      || die "Claude rejected the token (cut off when pasted?); nothing saved"
  fi
  read -rsp "GitHub token (fine-grained, empty to skip): " gh; echo
  # Empty values would reach git as an empty identity and break commits, so default to the host's.
  read -rp "git user.name [$(git config --global user.name)]: " name
  read -rp "git user.email [$(git config --global user.email)]: " email
  name="${name:-$(git config --global user.name)}"; email="${email:-$(git config --global user.email)}"
  [ -n "$name" ] && [ -n "$email" ] || die "git user.name and user.email are required; nothing saved"
  printf '%s' "$tok" > "$dir/claude.token"
  printf '%s' "$gh" > "$dir/gh.token"
  printf 'GIT_AUTHOR_NAME=%s\nGIT_AUTHOR_EMAIL=%s\nGIT_COMMITTER_NAME=%s\nGIT_COMMITTER_EMAIL=%s\n' \
    "$name" "$email" "$name" "$email" > "$dir/git.env"
  echo "saved account '$alias'. Running projects pick up new tokens on the next task."
}

account_login() { # proj account login <alias> codex|status (user only)
  # codex: shortcut for proj helper login codex <the account's helper, else <alias>> + proj helper use.
  local alias="${1:-}" tool="${2:-status}" h
  local use="usage: proj account login <alias> codex|status"
  valid_name "$alias" && [ -d "$(account_dir "$alias")" ] || die "$use (proj account ls)"
  case "$tool" in
    status) printf 'codex=%s\n' "$(helper_label "$alias" codex)"; return ;;
    codex)
      h="$(helper_link "$alias" "$tool")"; h="${h:-$alias}"
      helper_login "$tool" "$h"
      [ "$(helper_link "$alias" "$tool")" = "$h" ] || helper_use "$alias" "$tool" "$h" ;;
    *) die "$use" ;;
  esac
}

# --- helper accounts (Codex logins) --------------------------------------------
# A helper account is one ChatGPT (Codex) login: $HUB/helpers/<tool>/<name>/, the CLI's home folder (~/.codex).
# Listed apart from Claude accounts; each Claude account uses at most one per tool (accounts/<alias>/helpers:
# codex=<name>), and several Claude accounts may share one. The login is one file that the CLI refreshes in place, so
# it is shared by mounting the same folder, never by copying it.

HELPER_TOOLS="codex"
helper_dir() { printf '%s/helpers/%s/%s' "$HUB" "$1" "$2"; }   # helper_dir <tool> <name>

valid_tool() { [ "$1" = codex ]; }

helper_link() { # helper_link <alias> <tool>: the helper account the Claude account uses, empty for none
  local f; f="$(account_dir "$1")/helpers"
  [ ! -f "$f" ] || sed -n "s/^$2=//p" "$f" | tail -1
}

helper_set_link() { # helper_set_link <alias> <tool> <name|"">
  local f; f="$(account_dir "$1")/helpers"
  { [ ! -f "$f" ] || grep -v "^$2=" "$f" || true; [ -z "$3" ] || echo "$2=$3"; } > "$f.tmp" && mv "$f.tmp" "$f"
}

helper_state() { # helper_state <tool> <name>: yes when the CLI's credential file is there
  local d; d="$(helper_dir "$1" "$2")"
  [ -s "$d/auth.json" ] && echo yes || echo no
}

helper_names() { # helper_names <tool>: helper accounts of one tool, one per line
  local d
  for d in "$HUB/helpers/$1"/*/; do [ -d "$d" ] && basename "$d"; done
  return 0
}

helper_users() { # helper_users <tool> <name>: Claude accounts using it, space-separated
  local d out=""
  for d in "$HUB"/accounts/*/; do
    [ -d "$d" ] || continue
    [ "$(helper_link "$(basename "$d")" "$1")" != "$2" ] || out="$out${out:+ }$(basename "$d")"
  done
  echo "$out"
}

helper_label() { # helper_label <alias> <tool>: "<name>", "<name>(no login)" or "-"
  local h; h="$(helper_link "$1" "$2")"
  if [ -z "$h" ]; then echo -; elif [ "$(helper_state "$2" "$h")" = yes ]; then echo "$h"; else echo "$h(no login)"; fi
}

helper_mount() { # helper_mount <project> <tool>: host folder mounted at the CLI's home in the project's container
  local h; h="$(helper_link "$(project_var "$1" ACCOUNT)" "$2")"
  # No helper account: a folder of the project's own, so a login can never come from another account by accident.
  if [ -n "$h" ]; then helper_dir "$2" "$h"; else printf '%s/helpers/none/%s/%s' "$HUB" "$1" "$2"; fi
}

helper_need() { # helper_need <project> <tool>: dies unless the project's account uses a logged-in helper account
  local a h; a="$(project_var "$1" ACCOUNT)"; h="$(helper_link "$a" "$2")"
  [ -n "$h" ] || die "account $a has no $2 account: proj helper use $a $2 <name> (proj helper ls)"
  [ "$(helper_state "$2" "$h")" = yes ] || die "$2 account $h is not logged in: proj helper login $2 $h (in a terminal)"
  # The login is a mount: after proj account use during running tasks, the container still has the earlier account's.
  [ "$(helper_link "$(container_account "$1")" "$2")" = "$h" ] || [ -z "$(running_tasks "$1")" ] \
    || die "$1's container still has the $2 login of account $(container_account "$1"); try again when its running tasks are done"
}

helpers_migrate() { # logins kept in accounts/<alias>/codex (before helper accounts) become helper accounts <alias>
  local d a t moved="" accts=""
  for d in "$HUB"/accounts/*/; do
    [ -d "$d" ] || continue
    a="$(basename "$d")"
    for t in $HELPER_TOOLS; do
      [ -d "$d$t" ] && [ ! -L "$d$t" ] || continue
      if [ -z "$(ls -A "$d$t" 2>/dev/null)" ]; then rmdir "$d$t" 2>/dev/null || true; continue; fi
      [ ! -e "$(helper_dir "$t" "$a")" ] || continue   # a helper account of that name exists: leave both for the user
      ( umask 077; mkdir -p "$HUB/helpers/$t" ) && mv "$d$t" "$(helper_dir "$t" "$a")" || continue
      [ -n "$(helper_link "$a" "$t")" ] || helper_set_link "$a" "$t" "$a"
      moved="$moved $t/$a"
      case " $accts " in *" $a "*) ;; *) accts="$accts $a" ;; esac
    done
  done
  [ -n "$moved" ] || return 0
  echo "proj: moved Codex logins to helper accounts:$moved (proj helper ls)" >&2
  for a in $accts; do remount_account "$a" >&2; done
}

cmd_helper() {
  local sub="${1:-ls}"; shift || true
  case "$sub" in
    ls) helper_ls ;;
    login) valid_tool "${1:-}" && valid_name "${2:-}" || die "usage: proj helper login codex <name>"; helper_login "$1" "$2" ;;
    logout) helper_logout "$@" ;;
    rm) helper_rm "$@" ;;
    use) helper_use "$@" ;;
    *) die "usage: proj helper ls | login codex <name> | logout codex <name> | rm codex <name> | use <alias> codex <name>|-" ;;
  esac
}

helper_ls() {
  local t h any
  for t in $HELPER_TOOLS; do
    echo "$t"; any=""
    for h in $(helper_names "$t"); do
      any=1
      printf '  %-12s login=%-3s used by: %-16s %s\n' "$h" "$(helper_state "$t" "$h")" "$(helper_users "$t" "$h" | sed 's/^$/-/')" \
        "$(helper_usage_line "$t" "$h")"
    done
    [ -n "$any" ] || echo "  (none: proj helper login $t <name>)"
  done
}

helper_login() { # helper_login <tool> <name>: signs the helper account in, in a throwaway container (user only)
  local t="$1" h="$2" dir img=agent-hub:base
  dir="$(helper_dir "$t" "$h")"
  docker image inspect "$img" >/dev/null 2>&1 || die "$img is missing: proj build"
  ( umask 077; mkdir -p "$dir" )
  # Only this login folder is mounted: the login never touches the host's own ~/.codex.
  echo "Open the URL, sign in to ChatGPT for '$h' and enter the code (device code login must be allowed in ChatGPT settings)."
  docker run --rm -it -v "$dir:/home/node/.codex" "$img" codex login --device-auth
  echo "$t account '$h': login=$(helper_state "$t" "$h"); used by: $(helper_users "$t" "$h" | sed 's/^$/none (proj helper use <alias> '"$t $h"')/')"
}

helper_logout() { # helper_logout <tool> <name>: removes the login, keeps the account and who uses it
  local t="${1:-}" h="${2:-}" dir
  valid_tool "$t" && valid_name "$h" && [ -d "$(helper_dir "$t" "$h")" ] || die "usage: proj helper logout codex <name> (proj helper ls)"
  dir="$(helper_dir "$t" "$h")"
  # codex logout also revokes the token at OpenAI; the file goes in any case.
  ! docker image inspect agent-hub:base >/dev/null 2>&1 \
    || docker run --rm -v "$dir:/home/node/.codex" agent-hub:base codex logout >/dev/null 2>&1 || true
  rm -f "$dir/auth.json"
  rm -f "$HUB/usage/helpers/$t.$h.jsonl"
  echo "$t account '$h' logged out (still used by: $(helper_users "$t" "$h" | sed 's/^$/-/')). Sign in again: proj helper login $t $h"
}

helper_rm() { # helper_rm <tool> <name>: deletes a helper account no Claude account uses
  local t="${1:-}" h="${2:-}" u
  valid_tool "$t" && valid_name "$h" && [ -d "$(helper_dir "$t" "$h")" ] || die "usage: proj helper rm codex <name> (proj helper ls)"
  u="$(helper_users "$t" "$h")"
  [ -z "$u" ] || die "$t account $h is used by: $u. First: proj helper use <alias> $t <other>|-"
  [ "$(helper_state "$t" "$h")" = no ] || helper_logout "$t" "$h" >/dev/null
  rm -rf "$(helper_dir "$t" "$h")"; rm -f "$HUB/usage/helpers/$t.$h.jsonl"
  echo "removed $t account $h"
}

helper_use() { # helper_use <alias> <tool> <name>|-: which helper account a Claude account uses; recreates idle projects
  local a="${1:-}" t="${2:-}" h="${3:-}"
  local use="usage: proj helper use <alias> codex <name>|-"
  valid_name "$a" && [ -d "$(account_dir "$a")" ] && valid_tool "$t" && [ -n "$h" ] || die "$use"
  if [ "$h" = - ]; then h=""; else
    valid_name "$h" || die "$use"
    [ -d "$(helper_dir "$t" "$h")" ] || die "no $t account $h: proj helper login $t $h (proj helper ls)"
  fi
  helper_set_link "$a" "$t" "$h"
  echo "account $a: $t=$(helper_label "$a" "$t")"
  remount_account "$a"
}

remount_account() { # remount_account <alias>: re-creates the running containers of the account's projects (helper folders
  # are bind mounts, fixed when a container is created); projects with running tasks are named instead.
  local f n busy=""
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    n="$(basename "$f" .env)"
    [ "$(project_var "$n" ACCOUNT)" = "$1" ] || continue
    [ "$(docker inspect -f '{{.State.Running}}' "$(container "$n")" 2>/dev/null)" = true ] || continue   # next start mounts it
    if [ -n "$(running_tasks "$n")" ]; then busy="$busy $n"; else dc "$n" up -d >/dev/null 2>&1 && echo "  $n: re-created"; fi
  done
  [ -z "$busy" ] || echo "  running tasks in:$busy — after they finish: proj up <name>"
}

account_use() { # proj account use <project> <alias>: running tasks keep the account they started with
  local name="${1:-}" alias="${2:-}" cur
  require_project "$name"
  valid_name "$alias" && [ -s "$(account_dir "$alias")/claude.token" ] || die "account '$alias' has no Claude token (proj account ls)"
  cur="$(container_account "$name")"
  if [ -n "$(running_tasks "$name")" ]; then
    [ "$alias" = "$cur" ] || takes_task_account "$name" \
      || die "$name has running tasks and its container is from before per-task accounts; after they finish: proj build, proj up $name"
    set_var "$name" CONTAINER_ACCOUNT "$([ "$alias" = "$cur" ] || echo "$cur")"
    set_var "$name" ACCOUNT "$alias"
    set_var "$name" ACCOUNT_DIR "$(account_dir "$alias")"
    echo "$name: new tasks use account $alias ($(usage_line "$alias")); running ones keep theirs"
    [ "$alias" = "$cur" ] || echo "  GitHub token, commit name and Codex account stay $cur's until a task starts with none running"
    return
  fi
  set_var "$name" CONTAINER_ACCOUNT "$cur"   # cleared once the container has the new secrets
  set_var "$name" ACCOUNT "$alias"
  set_var "$name" ACCOUNT_DIR "$(account_dir "$alias")"
  recreate_for_account "$name"
  echo "$name now uses account $alias ($(usage_line "$alias"))"
}

recreate_for_account() { # recreate_for_account <project>: a container with the secrets of the project's account
  local a; a="$(project_var "$1" ACCOUNT)"
  # The token is a secret file; compose does not see a changed path as a change, so force it.
  dc "$1" up -d --force-recreate >/dev/null 2>&1 || die "could not recreate $1's containers (proj up $1)"
  [ "$(docker exec "$(container "$1")" sha256sum /run/secrets/claude_token | cut -d' ' -f1)" = \
    "$(shasum -a 256 "$(account_dir "$a")/claude.token" | cut -d' ' -f1)" ] \
    || die "$1's container does not have $a's token after recreating; check proj up $1"
  set_var "$1" CONTAINER_ACCOUNT ""
}

takes_task_account() { # takes_task_account <project>: its running container's image keeps a token given per task (image/profile.sh);
  # an older one would silently use the container's own account
  docker exec "$(container "$1")" grep -q AGENT_HUB_TASK_ACCOUNT /etc/profile.d/agent-hub.sh 2>/dev/null
}

account_ls() {
  local d a
  for d in "$HUB"/accounts/*/; do
    [ -d "$d" ] || continue
    a="$(basename "$d")"
    printf '%-12s claude=%s github=%s codex=%s  %s%s\n' "$a" \
      "$([ -s "$d/claude.token" ] && echo yes || echo no)" \
      "$([ -s "$d/gh.token" ] && echo yes || echo no)" \
      "$(helper_label "$a" codex)" \
      "$(usage_line "$a")" \
      "$([ "$a" = "$DEFAULT_ACCOUNT" ] && echo '  (default)' || true)"
  done
}
