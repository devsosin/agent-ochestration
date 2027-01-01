# Claude accounts, helper (Codex) accounts, the GitHub token. None of them belongs to a project: each task gets the Claude
# and the Codex account with the most room (lib/slots.sh, pick_helper), GitHub is one token for all projects.
#
#? Accounts and usage
#?   proj account ls | add <alias>               Claude accounts (add: terminal, user only); one task: proj task --account
#?   proj helper ls                              Codex (ChatGPT) accounts
#?   proj helper login|logout|rm codex <name>    sign in / sign out / delete (terminal, user only)
#?   proj helper relay [codex <name> on|off]     an account's own Relay key: its --codex tasks record their work with it (terminal, user only)
#?   proj github [set | use <alias>]             GitHub token and commit name of all projects (set, use: terminal, user only)

# --- accounts -----------------------------------------------------------------

account_dir() { printf '%s/accounts/%s' "$HUB" "$1"; }

cmd_account() {
  local sub="${1:-ls}"; shift || true
  case "$sub" in
    add) account_add "$@" ;;
    ls) account_lines ;;
    *) die "usage: proj account add <alias> | ls" ;;
  esac
}

account_add() {
  local alias="${1:-}" dir tok ans
  valid_name "$alias" || die "usage: proj account add <alias>"
  dir="$(account_dir "$alias")"
  if [ -d "$dir" ]; then
    read -rp "account '$alias' exists. replace its token? [y/N] " ans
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
  printf '%s' "$tok" > "$dir/claude.token"
  echo "saved account '$alias'. New tasks of every project may use it."
  [ -f "$(github_dir)/gh.token" ] || echo "GitHub token for all projects: proj github set"
}

# --- GitHub ---------------------------------------------------------------------
# $HUB/github/: gh.token and git.env (commit name), mounted in every project. Written in place: containers mount the file.

github_dir() { printf '%s/github' "$HUB"; }

github_copy() { # github_copy <account folder>: the token and commit name kept there before they were shared
  ( umask 077; mkdir -p "$(github_dir)"
    cat "$1/git.env" > "$(github_dir)/git.env" 2>/dev/null || true
    cat "$1/gh.token" > "$(github_dir)/gh.token" )
}

github_ready() { # the shared files exist; the first time they come from the accounts, which used to hold one each
  local d first="" names="" same=1
  [ ! -f "$(github_dir)/gh.token" ] || return 0
  for d in "$HUB"/accounts/*/; do
    [ -s "$d/gh.token" ] || continue
    names="$names $(basename "$d")"
    if [ -z "$first" ]; then first="$d"
    elif ! cmp -s "$first/gh.token" "$d/gh.token" || ! cmp -s "$first/git.env" "$d/git.env"; then same=""; fi
  done
  [ -n "$same" ] || die "the accounts have different GitHub tokens or commit names:$names. Pick the one for all projects, in a terminal: proj github use <alias> (proj github shows the names)"
  if [ -n "$first" ]; then github_copy "$first"; echo "proj: GitHub token and commit name of$names are now shared by all projects" >&2; return; fi
  ( umask 077; mkdir -p "$(github_dir)"; github_env "$(git config --global user.name || true)" "$(git config --global user.email || true)"
    : > "$(github_dir)/gh.token" )
  echo "proj: warning: no GitHub token, so no push and no pull requests: proj github set (in a terminal)" >&2
}

github_env() { # github_env <name> <email>: writes git.env, keeping other variables the user put there
  local f; f="$(github_dir)/git.env"
  { grep -vE '^GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL)=' "$f" 2>/dev/null || true
    # An empty value would reach git as an empty identity and break commits.
    [ -z "$1" ] || printf 'GIT_AUTHOR_NAME=%s\nGIT_COMMITTER_NAME=%s\n' "$1" "$1"
    [ -z "$2" ] || printf 'GIT_AUTHOR_EMAIL=%s\nGIT_COMMITTER_EMAIL=%s\n' "$2" "$2"; } > "$f.tmp"
  cat "$f.tmp" > "$f"; rm -f "$f.tmp"
}

github_who() { sed -n 's/^GIT_AUTHOR_NAME=//p; s/^GIT_AUTHOR_EMAIL=\(.*\)/<\1>/p' "$1/git.env" 2>/dev/null | paste -sd' ' -; }

cmd_github() { # proj github [set | use <alias>]
  local d tok name email
  case "${1:-}" in
    '')
      if [ -f "$(github_dir)/gh.token" ]; then
        echo "all projects: token=$([ -s "$(github_dir)/gh.token" ] && echo yes || echo no)  commits as $(github_who "$(github_dir)")"; return
      fi
      echo "not set yet: proj github set, or use the one of an account (proj github use <alias>)"
      for d in "$HUB"/accounts/*/; do [ ! -s "$d/gh.token" ] || printf '  %-12s commits as %s\n' "$(basename "$d")" "$(github_who "$d")"; done ;;
    use)
      valid_name "${2:-}" && [ -s "$(account_dir "$2")/gh.token" ] || die "usage: proj github use <alias> (an account that has a GitHub token: proj github)"
      github_copy "$(account_dir "$2")"
      echo "all projects use $2's GitHub token from the next task on; its commit name after proj up <name>" ;;
    set)
      read -rsp "GitHub token (fine-grained, empty keeps the current one): " tok; echo
      read -rp "git user.name [$(git config --global user.name)]: " name
      read -rp "git user.email [$(git config --global user.email)]: " email
      name="${name:-$(git config --global user.name || true)}"; email="${email:-$(git config --global user.email || true)}"
      [ -n "$name" ] && [ -n "$email" ] || die "git user.name and user.email are required; nothing saved"
      ( umask 077; mkdir -p "$(github_dir)"; github_env "$name" "$email"
        if [ -n "$tok" ] || [ ! -f "$(github_dir)/gh.token" ]; then printf '%s' "$tok" > "$(github_dir)/gh.token"; fi )
      echo "saved. All projects use the token from the next task on; a new commit name after proj up <name>" ;;
    *) die "usage: proj github [set | use <alias>]" ;;
  esac
}

# --- helper accounts (Codex logins) --------------------------------------------
# A helper account is one ChatGPT (Codex) login: $HUB/helpers/<tool>/<name>/, the CLI's home folder. Every project
# container has all of them at $CTR_CODEX/<name>, and each run picks one (CODEX_HOME). The login is one file that the CLI
# refreshes in place, so it is shared by mounting the same folder, never by copying it.

HELPER_TOOLS="codex"
helper_dir() { printf '%s/helpers/%s/%s' "$HUB" "$1" "$2"; }   # helper_dir <tool> <name>

valid_tool() { [ "$1" = codex ]; }

helper_state() { # helper_state <tool> <name>: yes when the CLI's credential file is there
  local d; d="$(helper_dir "$1" "$2")"
  [ -s "$d/auth.json" ] && echo yes || echo no
}

helper_names() { # helper_names <tool>: helper accounts of one tool, one per line
  local d
  for d in "$HUB/helpers/$1"/*/; do [ -d "$d" ] && basename "$d"; done
  return 0
}

helper_ready() { # helper_ready <tool> <name>: dies unless that helper account is logged in
  valid_name "$2" && [ -d "$(helper_dir "$1" "$2")" ] || die "no $1 account $2 (proj helper ls)"
  [ "$(helper_state "$1" "$2")" = yes ] || die "$1 account $2 is not logged in: proj helper login $1 $2 (in a terminal)"
}

pick_helper() { # pick_helper <tool> [fresh]: the logged-in helper account used least; nothing when there is none.
  # fresh: reads limits older than USAGE_STALE first, which takes a few seconds. One account needs no choice.
  local t="$1" h names="" n=0 f
  for h in $(helper_names "$t"); do [ "$(helper_state "$t" "$h")" != yes ] || { names="$names $h"; n=$((n + 1)); }; done
  [ "$n" -gt 1 ] || { echo $names; return; }
  if [ -n "${2:-}" ]; then
    for h in $names; do helper_usage_fresh "$t" "$h" || helper_usage_refresh "$t" "$h" >/dev/null 2>&1 & done; wait
  fi
  for h in $names; do   # one whose limits could not be read (expired login?) comes last
    f="$(helper_usage_file "$t" "$h")"
    printf '%s %s\n' "$(jq -r --argjson now "$(date +%s)" '([.windows[] | select(.resets_at == null or .resets_at > $now) | .used] | max // 0)
      + (if .error then 10 else 0 end)' "$f" 2>/dev/null || echo 0)" "$h"
  done | env LC_ALL=C sort -k1,1n -k2 | head -1 | cut -d' ' -f2
}

need_helper() { # need_helper <tool> [name]: that helper account, or the one used least; dies when it cannot be used
  local h="${2:-}"
  [ -n "$h" ] || h="$(pick_helper "$1" fresh)"
  [ -n "$h" ] || die "no logged-in $1 account: proj helper login $1 <name> (in a terminal)"
  helper_ready "$1" "$h"; echo "$h"
}

cmd_helper() {
  local sub="${1:-ls}"; shift || true
  case "$sub" in
    ls) helper_ls ;;
    login) valid_tool "${1:-}" && valid_name "${2:-}" || die "usage: proj helper login codex <name>"; helper_login "$1" "$2" ;;
    logout) helper_logout "$@" ;;
    rm) helper_rm "$@" ;;
    relay) helper_relay "$@" ;;
    *) die "usage: proj helper ls | login codex <name> | logout codex <name> | rm codex <name> | relay [codex <name> on|off]" ;;
  esac
}

helper_ls() {
  local t
  for t in $HELPER_TOOLS; do
    echo "$t"; helper_lines "$t"
    [ -n "$(helper_names "$t")" ] || echo "  (none: proj helper login $t <name>)"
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
  echo "$t account '$h': login=$(helper_state "$t" "$h")"
}

helper_logout() { # helper_logout <tool> <name>: removes the login, keeps the account
  local t="${1:-}" h="${2:-}" dir
  valid_tool "$t" && valid_name "$h" && [ -d "$(helper_dir "$t" "$h")" ] || die "usage: proj helper logout codex <name> (proj helper ls)"
  dir="$(helper_dir "$t" "$h")"
  # codex logout also revokes the token at OpenAI; the file goes in any case.
  ! docker image inspect agent-hub:base >/dev/null 2>&1 \
    || docker run --rm -v "$dir:/home/node/.codex" agent-hub:base codex logout >/dev/null 2>&1 || true
  rm -f "$dir/auth.json"
  rm -f "$HUB/usage/helpers/$t.$h.jsonl"
  echo "$t account '$h' logged out. Sign in again: proj helper login $t $h"
}

helper_rm() { # helper_rm <tool> <name>: deletes a helper account that no task runs on
  local t="${1:-}" h="${2:-}" u
  valid_tool "$t" && valid_name "$h" && [ -d "$(helper_dir "$t" "$h")" ] || die "usage: proj helper rm codex <name> (proj helper ls)"
  for u in $(running_tasks); do
    [ "$(run_account "$u")" != "$t:$h" ] || die "$t account $h is used by the running task $(basename "$u")"
  done
  [ "$(helper_state "$t" "$h")" = no ] || helper_logout "$t" "$h" >/dev/null
  rm -rf "$(helper_dir "$t" "$h")"; rm -f "$HUB/usage/helpers/$t.$h.jsonl"
  echo "removed $t account $h"
}
