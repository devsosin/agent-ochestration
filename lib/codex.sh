# proj ask: one Codex call. Codex tasks (proj task --codex) are in tasks.sh.
#
#? Tasks
#?   proj ask <name> codex [options] <prompt...|->   one read-only Codex call, no task
#?       --repo <folder>  --timeout <secs>
#?       --image <file.png> [--ref <path>]...    generate or edit an image
#?   proj ask codex --dir <folder> <prompt...|->     same for a folder that is no project (in WORKSPACE_ROOT or ASK_DIRS)

# Read-only for the hub (no --write): analysis answers on stdout, images (--image: GPT image) into the ask folder,
# which the container sees at $CTR_TASKS/asks/<id>/ (a task copies them in).
# Questions run in a throwaway container that has the folder read-only and neither tokens nor Docker: Codex's own
# read-only sandbox does not start under Docker's default seccomp profile. Images need no sandbox and use the project's.

ask_dir() { # ask_dir <folder>: its real path when Codex may look at it (inside WORKSPACE_ROOT or ASK_DIRS, no logins in it)
  local d r home hub ok=""
  d="$(cd "$1" 2>/dev/null && pwd -P)" || die "no folder $1"
  home="$(cd "$HOME" && pwd -P)"; hub="$(cd "$HUB" && pwd -P)"
  while IFS= read -r r; do
    [ -n "$r" ] && r="$(cd "$r" 2>/dev/null && pwd -P)" || continue
    case "$d/" in "${r%/}"/*) ok=1 ;; esac
  done <<EOF
$WORKSPACE_ROOT
$(printf '%s' "$ASK_DIRS" | tr ':' '\n')
EOF
  [ -n "$ok" ] || die "$1 is outside $(tilde "$WORKSPACE_ROOT"). The user can allow more folders: ASK_DIRS=/path/a:/path/b in $(tilde "$HUB/config")"
  case "$home/" in "${d%/}"/*) die "$1 contains the home folder with its logins; pick a folder inside it" ;; esac
  case "$hub/" in "${d%/}"/*) die "$1 contains $(tilde "$HUB") with the account tokens; pick a folder inside it" ;; esac
  case "$d/" in "$hub"/*|"$home"/.*) die "$1 is a settings folder that may hold logins; Codex does not get it" ;; esac
  printf '%s' "$d"
}

ask_run() { # ask_run <image> <Codex account> <folder to mount> <working dir> <refs> [ask-codex options...]; prompt on stdin
  local img="$1" h="$2" root="$3" cwd="$4" r m=(); shift 4
  for r in $1; do [ ! -d "$REFS_DIR/$r/.git" ] || m+=(--mount "type=bind,source=$REFS_DIR/$r,target=/refs/$r,readonly"); done
  shift
  docker run --rm -i --init --cap-drop ALL --security-opt no-new-privileges --memory 2g \
    --mount "type=bind,source=$root,target=$root,readonly" ${m[@]+"${m[@]}"} \
    -v "$(helper_dir codex "$h"):/home/node/.codex" \
    -w "$cwd" -e AGENT_HUB_PROJECT_DIR="$root" "$img" ask-codex --confined "$@" -
}

cmd_ask() { # proj ask <name> codex [--repo <folder>] [--image <file>] [--ref <path>]... [--timeout S] <prompt...|->
  local name="${1:-}" tool="${2:-}" sub="" img="" to="" prompt dir root id d h acc image refs="" rc=0 a=()
  local use="usage: proj ask <name> codex [--repo <folder>] [--image <file.png>] [--ref <path>]... [--timeout S] <prompt...|->
       proj ask codex --dir <folder> [--timeout S] <prompt...|->"
  if [ "$name $tool" = "codex --dir" ]; then   # no project: the default account's Codex account
    name=_ tool=codex acc="$DEFAULT_ACCOUNT" image=agent-hub:base   # "_" is no valid project name
    [ -n "$acc" ] || die "set DEFAULT_ACCOUNT in $(tilde "$HUB/config"): its Codex account answers"
    [ $# -ge 3 ] || die "$use"
    root="$(ask_dir "$3")"; shift 3
    helper_ready "$acc" codex
  else
    require_project "$name"
    case "$tool" in codex) shift 2 ;; *) die "$use" ;; esac
    helper_need "$name" "$tool"
    acc="$(project_var "$name" ACCOUNT)"; image="$(project_var "$name" IMAGE)"; refs="$(project_var "$name" REFS)"
    root="$(project_var "$name" PROJECT_DIR)"
  fi
  while :; do
    case "${1:-}" in
      --repo) sub="${2:-}"; shift 2 ;;
      --image) img="${2:-}"; shift 2 ;;   # file name in the ask folder
      --ref) a+=(--ref "${2:-}"); shift 2 ;;   # image path in the container, relative to the working directory
      --timeout) to="${2:-}"; shift 2 ;;
      --*) die "unknown option: $1" ;;
      *) break ;;
    esac
  done
  if [ "${1:-}" = - ]; then prompt="$(cat)"; else prompt="$*"; fi
  [ -n "$prompt" ] || die "$use"
  [ ${#a[@]} = 0 ] || [ -n "$img" ] || die "--ref goes with --image"
  case "$img" in */*|.*) die "--image takes a file name (saved in the ask folder), not a path" ;; esac
  [ -z "$to" ] || [[ "$to" =~ ^[0-9]+$ ]] || die "--timeout takes seconds"
  [ "$name" != _ ] || [ -z "$sub$img" ] || die "--repo and --image need a project: proj ask <name> codex …"
  dir="$root"
  if [ -n "$sub" ]; then
    [ -d "$dir/$sub" ] || die "no folder $sub in $name; repos: $(ws_repos "$dir")"
    dir="$dir/$sub"
  fi
  mkdir -p "$HUB/tasks/$name/asks"
  while :; do   # same scheme as task ids; mkdir reserves the id atomically
    id="$(date +%y%m%d-%H%M%S)-$(printf '%04d' $((RANDOM % 10000)))-$tool"; d="$HUB/tasks/$name/asks/$id"
    mkdir "$d" 2>/dev/null && break
  done
  printf '%s\n' "$prompt" > "$d/prompt.txt"
  [ -z "$to" ] || a+=(--timeout "$to")
  if [ -n "$img" ]; then
    ensure_up "$name"
    a+=(--image "$CTR_TASKS/asks/$id/$img")
    docker exec -i -w "$dir" -e AGENT_HUB_PROJECT_DIR="$root" "$(container "$name")" "ask-$tool" "${a[@]}" - < "$d/prompt.txt" > "$d/answer.md" || rc=$?
  else
    h="$(helper_link "$acc" "$tool")"
    ask_run "${image:-agent-hub:base}" "$h" "$root" "$dir" "$refs" ${a[@]+"${a[@]}"} < "$d/prompt.txt" > "$d/answer.md" || rc=$?
    [ "$rc" != 2 ] || echo "proj: an image from before this feature does not know --confined: proj build" >&2
  fi
  cat "$d/answer.md"
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$name" "$tool" "$rc" "$id" >> "$HUB/ask.log"
  echo "ask $id ($tool, exit $rc): $(tilde "$d")${img:+ · container: $CTR_TASKS/asks/$id/$img}" >&2
  return "$rc"
}
