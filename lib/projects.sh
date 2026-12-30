# Projects: register, start, stop, remove; the images they run.
#
#? Projects
#?   proj ls                                     projects, container state, tasks in progress and in queue, their account and size
#?   proj new <name> [options]                   register a folder, clone a repo or create one
#?       --repo <URL|owner/name> | --create [--public] | --workspace
#?       --alias <별칭>  --image <image>  --mem 6g  --profile dev|marketing
#?       --allow-copy             clone although the repo is in the workspace already (otherwise that folder is opened)
#?   proj add <workspace> <folder> [--repo <URL|owner/name> | --create [--public]]   add a repo to a workspace
#?   proj up|down|shell <name>                   start or re-create / stop / open a shell in the container (shell: --account <alias>)
#?   proj rm <name> [--purge] [--yes]            remove containers and what the agent started in Docker
#?       --purge                  also the folder, task records and transcripts
#? Project settings
#?   proj alias <name> <별칭>                    name the hub matches (e.g. 스모크)
#?   proj image <name> agent-hub:base|web|rust|rust-web   (new and add pick it from the code)
#? This machine
#?   proj build                                  build the images (also updates Claude Code), prune replaced ones; then proj up <name>

# Agent images carry the git tree of image/ they were built from, so a host proj newer than the images (pulled, not
# rebuilt) is noticed: agent-run, hooks and plugin loading live in the image, settings come from the host.
IMAGE_REV_LABEL=agent-hub.image-rev
image_rev() { git -C "$REPO_DIR" rev-parse -q --verify HEAD:image 2>/dev/null || true; }

label_of() { # label_of image|container <name>: the image-rev label, empty when missing
  local v; v="$(docker "$1" inspect -f "{{index .Config.Labels \"$IMAGE_REV_LABEL\"}}" "$2" 2>/dev/null)" || return 0
  [ "$v" = "<no value>" ] || printf '%s' "$v"
}

image_stale() { # image_stale <name>: warns (stderr) when the project's container runs an agent-hub image older than image/
  local c img want
  c="$(container "$1")"; want="$(image_rev)"
  img="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)" || return 0
  case "$img" in agent-hub:*) ;; *) return 0 ;; esac   # an image of the user's own
  [ -n "$want" ] || return 0
  if [ "$(label_of image "$img")" != "$want" ]; then
    echo "proj: warning: $img was built from an older image/ than this checkout of agent-hub (agent-run, hooks and plugin loading may be missing): run proj build, then proj up $1" >&2
  elif [ "$(label_of container "$c")" != "$want" ]; then
    echo "proj: warning: $1's container still runs an older $img: run proj up $1" >&2
  fi
}

claude_code_latest() { # the newest Claude Code version on npm, or "latest" when npm cannot be read
  local v
  v="$(curl -fsS --max-time 10 https://registry.npmjs.org/@anthropic-ai/claude-code/latest 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true)"
  echo "${v:-latest}"
}

BUILD_CACHE_MAX=20gb   # of the whole builder; the least recently used goes first
build_prune() { # after a build: untagged images of ours (one a container still uses stays) and cache over the limit. Never volumes.
  docker image prune -f --filter "label=$IMAGE_REV_LABEL" || echo "proj: warning: could not remove the replaced images" >&2
  docker buildx prune -f --max-used-space "$BUILD_CACHE_MAX" >/dev/null \
    || echo "proj: warning: could not limit the build cache (docker buildx prune --max-used-space needs a recent buildx)" >&2
}

cmd_build() {
  docker build --label "$IMAGE_REV_LABEL=$(image_rev)" -t agent-hub:dockerproxy "$REPO_DIR/dockerproxy"
  local tg f name want ver
  # An exact version, not "latest": Docker would reuse the cached install layer and keep the old CLI (and its model aliases).
  ver="$(claude_code_latest)"
  for tg in base web rust rust-web; do
    docker build --target "$tg" --build-arg "CLAUDE_CODE_VERSION=$ver" --label "$IMAGE_REV_LABEL=$(image_rev)" -t "agent-hub:$tg" "$REPO_DIR/image"
  done
  build_prune
  # Images before the web split had Playwright in base: point out projects whose code now needs another image.
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    name="$(basename "$f" .env)"
    want="$(image_union "$(project_var "$name" IMAGE)" "$(image_for "$(project_var "$name" PROJECT_DIR)")")"
    [ "$want" = "$(project_var "$name" IMAGE)" ] || echo "note: $name uses $(project_var "$name" IMAGE), its code needs $want: proj image $name $want"
  done
}

# Playwright browsers in the shared volume whose files nobody read for BROWSER_DAYS (access times). Playwright's own cleanup
# is off (Dockerfile): it judges by the paths of one container and would delete the browsers of every other project.
# Where the disk keeps no access times this counts from the download, so a browser is downloaded again now and then.
browsers_clean() { # from proj idle, once a day, never while a task runs
  local f img stamp="$HUB/browsers.stamp"
  [ "$BROWSER_DAYS" != 0 ] && [ -z "$(find "$stamp" -mmin -1440 2>/dev/null)" ] || return 0
  docker volume inspect "$BROWSERS_VOLUME" >/dev/null 2>&1 || return 0
  for f in "$HUB"/projects/*.env; do
    [ ! -f "$f" ] || [ -z "$(running_tasks "$(basename "$f" .env)")" ] || return 0
  done
  for img in agent-hub:web agent-hub:rust-web ""; do
    [ -n "$img" ] || return 0
    ! docker image inspect "$img" >/dev/null 2>&1 || break
  done
  touch "$stamp"
  docker run --rm --network none -u root --entrypoint sh -v "$BROWSERS_VOLUME:/browsers" "$img" -c "$BROWSERS_CLEAN_SH" sh /browsers "$BROWSER_DAYS" 2>/dev/null \
    | sed "s/^/$(date '+%F %T') /" || true
}
BROWSERS_CLEAN_SH='for d in "$1"/*-[0-9]*/; do
  [ -d "$d" ] && [ -z "$(find "$d" -type f -atime "-$2" | head -n 1)" ] || continue
  rm -rf "$d" && echo "removed browser $(basename "$d") (unused for $2 days)"
done'

cmd_new() {
  local name="${1:-}" repo="" create="" copy="" ws=0 image="" mem="6g" alias="" profile=dev dir found=""
  valid_name "$name" || die "usage: proj new <name> [--repo URL|owner/name | --create [--public] | --workspace] [--alias 별칭] [--image I] [--mem 6g] [--profile dev|marketing]"
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) repo="$2"; shift 2 ;;
      --create) create="${create:-private}"; shift ;;
      --public) create=public; shift ;;
      --workspace) ws=1; shift ;;
      --allow-copy) copy=1; shift ;;
      --image) image="$2"; shift 2 ;;
      --mem) mem="$2"; shift 2 ;;
      --alias) alias="$2"; shift 2 ;;
      --profile) profile="$2"; shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [ -z "$repo" ] || [ -z "$create" ] || die "--repo and --create are exclusive"
  # The repository may be here already, also under another name: open that folder instead of a second copy.
  if [ -n "$repo" ] && [ -z "$copy" ]; then
    found="$(checkouts "$repo")"
    ! printf '%s\n' "$found" | grep -xF "$name" >/dev/null || [ -f "$(env_file "$(printf '%s\n' "$found" | sed 's#/.*##;q')")" ] || found="$name"
    if [ -n "$found" ]; then
      name="$(printf '%s\n' "$found" | sed 's#/.*##;q')"
      if [ -f "$(env_file "$name")" ]; then
        [ -n "$(running_tasks "$name")" ] || dc "$name" up -d
        echo "already here: project '$name' ($(tilde "$WORKSPACE_ROOT/$(printf '%s\n' "$found" | head -1)"))"
        return
      fi
      [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" = 1 ] || die "several folders hold $repo: $(echo $found). Pick one: proj new <folder>"
      valid_name "$name" || die "$repo is already at $(tilde "$WORKSPACE_ROOT/$found"); rename that folder to register it"
      echo "already here: $(tilde "$WORKSPACE_ROOT/$found")"
      repo=""; [ "$found" = "$name" ] || ws=1
    fi
  fi
  [ ! -f "$(env_file "$name")" ] || die "project already registered: $name"
  [ "$(printf '%s' "$name" | tr 'A-Z' 'a-z')" != refs ] || die "refs is reserved for reference repos ($(tilde "$REFS_DIR"), proj ref)"
  valid_profile "$profile" || die "unknown profile: $profile (profiles: $(profiles))"
  [ -n "$(accounts_ready)" ] || die "no Claude account: proj account add <alias> (in a terminal)"
  github_ready
  [ -d "$HARNESS_DIR" ] || die "harness not found at $HARNESS_DIR (set HARNESS_DIR)"

  dir="$WORKSPACE_ROOT/$name"
  if [ "$ws" = 1 ]; then
    # A workspace holds several repos; add them with `proj add`.
    [ -z "$repo$create" ] || die "--workspace starts empty; add repos with proj add $name <repo> --repo|--create"
    mkdir -p "$dir"
  else
    fetch_repo "$dir" "$repo" "$create"
  fi
  dir="$(cd "$dir" && pwd -P)"
  if [ -z "$image" ]; then
    # Marketing work needs no toolchain or browser; switch with proj image when it does.
    if [ "$profile" = marketing ]; then image=agent-hub:base; else image="$(image_for "$dir")"; fi
  fi

  mkdir -p "$HUB/projects" "$HUB/tasks/$name"
  cat > "$(env_file "$name")" <<EOF
PROJECT_NAME=$name
PROJECT_DIR=$dir
TASKS_DIR=$HUB/tasks/$name
HARNESS_DIR=$HARNESS_DIR
IMAGE=$image
MEM_LIMIT=$mem
PROFILE=$profile
ALIAS=$alias
EOF
  docker volume create cargo-registry >/dev/null
  docker volume create cargo-git >/dev/null
  local kept=""; [ ! -f "$(settings_file "$name")" ] || kept=1   # left by an earlier proj rm
  dc "$name" up -d
  sync_lsp "$name"
  echo "project '$name' ready: $(tilde "$dir") (image $image)"
  [ -z "$kept" ] || { echo "plugin settings from before proj rm are back (change: proj plugin $name add|rm <plugin>):"; plugin_ls "$name"; }
}

uses_rust() { [ -f "$1/Cargo.toml" ] || ls "$1"/*/Cargo.toml >/dev/null 2>&1; }
uses_web() { [ -f "$1/package.json" ] || ls "$1"/*/package.json >/dev/null 2>&1; }

# Images (image/Dockerfile targets): base, web (Playwright), rust (toolchain, rust-analyzer), rust-web (both).
image_name() { # image_name <rust 0|1> <web 0|1>
  case "$1$2" in 11) echo agent-hub:rust-web ;; 10) echo agent-hub:rust ;; 01) echo agent-hub:web ;; *) echo agent-hub:base ;; esac
}

image_for() { # image_for <dir>: the image the code in <dir> needs (a workspace: its repos one level down)
  local r=0 w=0; uses_rust "$1" && r=1; uses_web "$1" && w=1; image_name "$r" "$w"
}

image_union() { # image_union <current> <needed>: our smallest image with both; an image of the user's own stays as it is
  local r=0 w=0 i
  case "$1" in agent-hub:base|agent-hub:web|agent-hub:rust|agent-hub:rust-web) ;; *) echo "$1"; return ;; esac
  for i in "$1" "$2"; do
    case "$i" in *rust*) r=1 ;; esac
    case "$i" in *web) w=1 ;; esac
  done
  image_name "$r" "$w"
}

# Claude Code's rust-analyzer LSP plugin, on in Rust images when its marketplace is on the host.
LSP_PLUGIN=rust-analyzer-lsp@claude-plugins-official
sync_lsp() { # sync_lsp <name>
  local on m="${LSP_PLUGIN#*@}"
  on="$(plugin_on "$1" "$LSP_PLUGIN" && echo true || echo false)"
  case "$(project_var "$1" IMAGE)" in
    agent-hub:rust|agent-hub:rust-web)
      [ "$on" != true ] || return 0
      if [ -d "$PLUGINS_DIR/$m" ]; then plugin_add "$1" "$LSP_PLUGIN" >/dev/null && echo "$1: rust-analyzer LSP on ($LSP_PLUGIN)"
      else echo "note: for rust-analyzer in Claude Code, run: proj plugin source add anthropics/claude-plugins-official (then proj image $1 $(project_var "$1" IMAGE))"; fi ;;
    *) [ "$on" != true ] || plugin_rm "$1" "$LSP_PLUGIN" >/dev/null ;;   # no rust-analyzer in this image
  esac
}

repo_key() { # repo_key <URL | owner/name>: host/owner/name, the same for every way to write one repository
  printf '%s\n' "$1" | tr 'A-Z' 'a-z' | sed -E 's#^[a-z+]+://##; s#^[^/@]*@##; s#^([^/:]+):([0-9]+/)?#\1/#; s#/+$##; s#\.git$##; s#^([^/]+/[^/]+)$#github.com/\1#'
}

checkouts() { # checkouts <URL | owner/name>: its folders in the workspace root (web, shop/api), registered ones first
  local key root r p new=""
  key="$(repo_key "$1")"; root="$(cd "$WORKSPACE_ROOT" && pwd -P)"
  for r in "$root"/*/ "$root"/*/*/; do
    p="${r%/}"
    # Not reference repos, the harness, or a submodule of a repo.
    [ -e "$p/.git" ] && [ ! -e "$(dirname "$p")/.git" ] || continue
    [ ! "$p" -ef "$HARNESS_DIR" ] && [ ! "$(dirname "$p")" -ef "$REFS_DIR" ] || continue
    [ "$(repo_key "$(git -C "$p" remote get-url origin 2>/dev/null || true)")" = "$key" ] || continue
    p="${p#"$root"/}"
    if [ -f "$(env_file "${p%%/*}")" ]; then echo "$p"; else new="$new$p
"; fi
  done
  printf '%s' "$new"
}

fetch_repo() { # fetch_repo <dir> <repo: URL | owner/name | ""> <create: "" | private | public>
  local dir="$1" repo="$2" create="$3"
  if [ -n "$repo" ]; then
    [ ! -e "$dir" ] || die "$dir exists; drop --repo to adopt it"
    case "$repo" in
      *://*|git@*) host_git clone "$repo" "$dir" ;;
      */*) gh repo clone "$repo" "$dir" ;;   # host gh login, so private repos work too
      *) die "--repo takes a URL or owner/name: $repo" ;;
    esac
  elif [ ! -e "$dir" ]; then
    # An initial commit lets tasks branch into worktrees from the start.
    mkdir -p "$dir" && git -C "$dir" init -q -b main && git -C "$dir" commit -q --allow-empty -m "Initial commit"
  elif [ -n "$create" ]; then
    die "$dir exists; --create only makes new repos"
  fi
  if [ -n "$create" ]; then
    # Repo creation needs admin rights, so it uses the host's gh login, never a project token.
    gh repo create "$(basename "$dir")" "--$create" --source "$dir" --remote origin --push
  fi
}

cmd_add() { # proj add <workspace> <repo-folder> [--repo URL|owner/name | --create [--public]]
  local name="${1:-}" sub="${2:-}" repo="" create="" copy="" dir cur want
  require_project "$name"
  valid_name "$sub" || die "usage: proj add <workspace> <repo-folder> [--repo URL|owner/name | --create [--public]]"
  shift 2
  while [ $# -gt 0 ]; do
    case "$1" in
      --repo) repo="$2"; shift 2 ;;
      --create) create="${create:-private}"; shift ;;
      --public) create=public; shift ;;
      --allow-copy) copy=1; shift ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [ -z "$repo" ] || [ -z "$create" ] || die "--repo and --create are exclusive"
  dir="$(project_var "$name" PROJECT_DIR)"
  ! is_repo "$dir" || die "$name is a single-repo project; proj add is for workspaces (proj new <name> --workspace)"
  if [ -n "$repo" ] && [ -z "$copy" ]; then
    cur="$(checkouts "$repo" | head -1)"
    [ -z "$cur" ] || die "$repo is already at $(tilde "$WORKSPACE_ROOT/$cur") (a second one: --allow-copy)"
  fi
  fetch_repo "$dir/$sub" "$repo" "$create"
  echo "added $sub to $name ($(tilde "$dir/$sub"))"
  cur="$(project_var "$name" IMAGE)"; want="$(image_union "$cur" "$(image_for "$dir/$sub")")"
  if [ "$want" != "$cur" ]; then
    if [ -z "$(running_tasks "$name")" ]; then
      set_var "$name" IMAGE "$want" && dc "$name" up -d >/dev/null 2>&1
      sync_lsp "$name"
      echo "switched $name to $want (for $sub)"
    else
      echo "note: $sub needs $want; switch after tasks finish: proj image $name $want"
    fi
  fi
}

cmd_image() { # proj image <name> <image>
  require_project "${1:-}"
  [ -n "${2:-}" ] || die "usage: proj image <name> agent-hub:base|web|rust|rust-web"
  [ -z "$(running_tasks "$1")" ] || die "$1 has running tasks; recreating the container would kill them"
  set_var "$1" IMAGE "$2" && dc "$1" up -d && sync_lsp "$1"
}

cmd_ls() {
  local f name state states dir kind tasks t waiting
  # One docker call for every container; a task can only run in a running one, so the others are not asked.
  states="$(docker ps -a --format '{{.Names}} {{.State}}' 2>/dev/null)" || states=""
  waiting="$(queue_tasks)"
  # A running or waiting task has a line of its own: accounts belong to tasks, not to projects.
  # ALIAS goes last: printf pads by bytes, so Korean aliases would misalign later columns.
  printf '%-24s %-5s %-10s %-6s %s\n' PROJECT KIND STATE TASKS ALIAS
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    name="$(basename "$f" .env)"
    state="$(printf '%s\n' "$states" | awk -v c="$(container "$name")" '$1 == c {print $2}')"
    tasks=""; [ "$state" != running ] || tasks="$(running_tasks "$name")"
    dir="$(project_var "$name" PROJECT_DIR)"
    if [ ! -d "$dir" ]; then kind=gone; elif is_repo "$dir"; then kind=repo; else kind=ws; fi
    printf '%-24s %-5s %-10s %-6s %s\n' "$name" "$kind" "${state:-absent}" \
      "$(printf '%s' "$tasks" | grep -c . || true)" "$(project_var "$name" ALIAS)"
    for t in $tasks; do
      printf '  - %-19s  in progress  %s%s\n' "${t##*/}" "$(run_account "$t")" "$([ "$(meta "$t" AGENT)" = codex ] || echo "  $(task_size "$t")")"
    done
    printf '%s\n' "$waiting" | awk -v p="$name" '$1 == p { printf "  - %-19s  in queue     %s  %s\n", $2, $3, $4 }'
  done
}

cmd_up() {
  require_project "${1:-}"
  container_ready "$1"   # up would re-create it under its running tasks
  dc "$1" up -d
}
cmd_down() { require_project "${1:-}"; stop_started "$1"; dc "$1" down; }

cmd_rm() { # proj rm <name> [--purge] [--yes]
  local name="${1:-}" purge=0 yes=0 dir unsaved what ans root
  require_project "$name"; shift
  while [ $# -gt 0 ]; do
    case "$1" in --purge) purge=1 ;; --yes) yes=1 ;; *) die "unknown option: $1" ;; esac; shift
  done
  [ -z "$(running_tasks "$name")" ] || die "$name has running tasks"
  dir="$(project_var "$name" PROJECT_DIR)"
  what="containers, Claude config and build volumes, and the containers/volumes/networks the agent started (label agent-hub.project=$name)"
  if [ "$purge" = 1 ]; then
    root="$(cd "$WORKSPACE_ROOT" && pwd -P)"
    case "$dir" in "$root"/?*) ;; *) die "refusing to delete $dir: not inside $root" ;; esac
    unsaved="$(unsaved_work "$dir")"
    [ -z "$unsaved" ] || die "nothing removed — $dir has work that exists nowhere else:
$unsaved"
    what="$what, folder $dir, plugin settings, task records and transcripts, the hub's HUB.md for it"
  fi
  if [ "$yes" = 0 ]; then
    # Piped input is not consent: a person answers at a terminal; an agent passes --yes after the user agreed.
    [ -t 0 ] || die "confirmation needed: rerun with --yes after the user agrees to remove $what"
    read -rp "remove $what of '$name'? [y/N] " ans
    [ "$ans" = y ] || exit 0
  fi
  rm_started "$name"
  dc "$name" down -v
  # The plugin settings stay for the next proj new; not in the task records, which the container can write.
  rm -f "$(env_file "$name")" "$(refs_file "$name")" "$(build_file "$name")" "$(relay_token_file "$name")"
  if [ "$purge" = 1 ]; then
    rm -f "$(settings_file "$name")"
    rm -rf "$dir" "$HUB/tasks/$name" "$HUB/sessions/$name" "$(hub_dir)/projects/$name"
    echo "removed $what"
  else
    echo "removed. kept: $(tilde "$dir"), $(tilde "$HUB/tasks/$name"), plugin settings (proj rm --purge also deletes them)"
  fi
}

unsaved_work() { # prints what would be lost by deleting the checkout; empty when everything is on a remote
  local w n e
  if ! is_repo "$1"; then
    # Workspace: check each repo; anything else at the top level exists only here.
    for e in "$1"/* "$1"/.[!.]*; do
      [ -e "$e" ] || continue
      case "$(basename "$e")" in .worktrees|.pnpm-store|.DS_Store) continue ;; esac
      if [ -d "$e" ] && is_repo "$e"; then unsaved_work "$e"; else echo "not in any repo: $e"; fi
    done
    return 0
  fi
  for w in $(git -C "$1" worktree list --porcelain | sed -n 's/^worktree //p'); do
    if [ -n "$(git -C "$w" status --porcelain 2>/dev/null)" ]; then echo "uncommitted changes in $w"; fi
  done
  n="$(git -C "$1" rev-list --branches --not --remotes | wc -l | tr -d ' ')"
  if [ "$n" != 0 ]; then echo "$n commit(s) on no remote: git -C $1 log --branches --not --remotes"; fi
}

cmd_alias() { # proj alias <name> <alias, e.g. 스모크>
  local name="${1:-}" alias="${2:-}"
  require_project "$name"
  [ -n "$alias" ] && [ "$alias" = "$(printf '%s' "$alias" | tr -d '\n=')" ] || die "usage: proj alias <name> <alias>"
  set_var "$name" ALIAS "$alias"
  echo "$name = $alias"
}

cmd_shell() { # proj shell <name> [--account <alias>]: claude and ask-codex work in it, on the accounts used least
  local a=""; require_project "${1:-}"
  case "${2:-}" in '') ;; --account) a="${3:-}"; valid_name "$a" && [ -s "$(account_dir "$a")/claude.token" ] || die "account '$a' has no Claude token (proj account ls)" ;;
    *) die "usage: proj shell <name> [--account <alias>]" ;; esac
  ensure_up "$1"
  [ -n "$a" ] || a="$(best_account small "$(slot_users)")"; [ -n "$a" ] || a="$(accounts_ready | head -1)"
  [ -n "$a" ] || die "no Claude account: proj account add <alias>"
  run_env "$a"; echo "Claude account $a" >&2
  docker exec -it "${RUN_ENV[@]}" -e HEAVY_SLOTS="$HEAVY_SLOTS" -w "$(project_var "$1" PROJECT_DIR)" "$(container "$1")" bash -l
}
