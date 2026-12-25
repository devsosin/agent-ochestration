# proj ask: one Codex call. Codex tasks (proj task --codex) are in tasks.sh.
#
#? Tasks
#?   proj ask <name> codex [options] <prompt...|->   one read-only Codex call, no task
#?       --repo <folder>  --timeout <secs>
#?       --image <file.png> [--ref <path>]...    generate or edit an image

# Read-only for the hub (no --write): analysis answers on stdout, images (--image: GPT image) into the ask folder,
# which the container sees at $CTR_TASKS/asks/<id>/ (a task copies them in).
cmd_ask() { # proj ask <name> codex [--repo <folder>] [--image <file>] [--ref <path>]... [--timeout S] <prompt...|->
  local name="${1:-}" tool="${2:-}" sub="" img="" to="" prompt dir id d rc=0 a=()
  local use="usage: proj ask <name> codex [--repo <folder>] [--image <file.png>] [--ref <path>]... [--timeout S] <prompt...|->"
  require_project "$name"
  case "$tool" in codex) shift 2 ;; *) die "$use" ;; esac
  helper_need "$name" "$tool"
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
  dir="$(project_var "$name" PROJECT_DIR)"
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
  ensure_up "$name"
  [ -z "$to" ] || a+=(--timeout "$to")
  [ -z "$img" ] || a+=(--image "$CTR_TASKS/asks/$id/$img")
  docker exec -i -w "$dir" -e AGENT_HUB_PROJECT_DIR="$(project_var "$name" PROJECT_DIR)" "$(container "$name")" "ask-$tool" ${a[@]+"${a[@]}"} - < "$d/prompt.txt" > "$d/answer.md" || rc=$?
  cat "$d/answer.md"
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%F %T')" "$name" "$tool" "$rc" "$id" >> "$HUB/ask.log"
  echo "ask $id ($tool, exit $rc): $(tilde "$d")${img:+ · container: $CTR_TASKS/asks/$id/$img}" >&2
  return "$rc"
}
