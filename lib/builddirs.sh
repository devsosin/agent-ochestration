# Build folders that outlive the container: folders below /usr/local/cargo of a Rust project, each on a volume of its own.
#
#? Project settings
#?   proj build-dir <name> [<folder>...|off]     keep these folders of /usr/local/cargo on volumes, so that a new container does
#?                                               not build from scratch; without a folder: show them

# For projects that build outside their own folder (cargo's build.build-dir). A plain target/ is in the project folder, on
# the host, and stays anyway. BUILD_DIRS in the project's env file; volumes proj-<name>_build-<folder>, gone with proj rm.
CARGO_DIR=/usr/local/cargo
build_file() { printf '%s/projects/%s.build.yml' "$HUB" "$1"; }
build_volume() { printf '%s_build-%s' "$(compose_name "$1")" "$2"; }
build_override() { # build_override <name>: writes the compose file that mounts them and prints its path (none: nothing)
  local f d mounts="" vols=""; f="$(build_file "$1")"
  for d in $(project_var "$1" BUILD_DIRS 2>/dev/null || true); do
    mounts="$mounts      - build-$d:$CARGO_DIR/$d
"; vols="$vols  build-$d:
"
  done
  if [ -z "$mounts" ]; then rm -f "$f"; return 0; fi
  printf 'services:\n  agent:\n    volumes:\n%svolumes:\n%s' "$mounts" "$vols" > "$f"
  printf '%s' "$f"
}
build_owner() { # build_owner <name>: after `up`; a new volume belongs to root, builds run as node
  local d
  for d in $(project_var "$1" BUILD_DIRS 2>/dev/null || true); do
    docker exec -u root "$(container "$1")" chown node:node "$CARGO_DIR/$d" </dev/null >/dev/null 2>&1 \
      || echo "warning: $CARGO_DIR/$d is not writable in $1; builds there will fail" >&2
  done
}

cmd_build-dir() { # proj build-dir <name> [<folder>...|off]
  local name="${1:-}" d list="" old
  require_project "$name"; shift
  old="$(project_var "$name" BUILD_DIRS)"
  if [ $# = 0 ]; then
    [ -n "$old" ] || echo "none"
    for d in $old; do echo "$CARGO_DIR/$d  (volume $(build_volume "$name" "$d"))"; done
    return
  fi
  if [ "$*" != off ]; then
    case "$(project_var "$name" IMAGE)" in *rust*) ;; *) die "$name does not use a Rust image (proj image)" ;; esac
    for d; do
      d="${d#"$CARGO_DIR"/}"; d="${d%/}"
      [[ "$d" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "not a folder directly below $CARGO_DIR: $d"
      case "$d" in registry|git|bin|env|off) die "$CARGO_DIR/$d is cargo's own" ;; esac
      case " $list " in *" $d "*) ;; *) list="${list:+$list }$d" ;; esac
    done
  fi
  [ -z "$(running_tasks "$name")" ] || busy "$name has running tasks; re-creating the container would kill them"
  set_var "$name" BUILD_DIRS "$list"; dc "$name" up -d
  for d in $old; do
    case " $list " in *" $d "*) ;; *) echo "$CARGO_DIR/$d is no longer kept. Its volume is still there: docker volume rm $(build_volume "$name" "$d")" ;; esac
  done
}

# Each checkout and worktree has a build folder of its own ({workspace-path-hash}: <2 hex>/<14 hex>), several GB each. The
# ones nobody read or wrote for BUILD_DAYS go; anything else in the volume stays. Moved away first, so that a build that
# starts meanwhile finds nothing instead of half of it.
BUILD_CLEAN_SH='rm -rf "$1"/.agent-hub-old.*
for d in "$1"/[0-9a-f][0-9a-f]/[0-9a-f]*/; do
  d="${d%/}"; n="${d##*/}"
  case "$n" in *[!0-9a-f]*) continue ;; esac
  [ -d "$d" ] && [ ! -L "$d" ] && [ ${#n} = 14 ] || continue
  [ -z "$(find "$d" \( -atime "-$2" -o -mtime "-$2" \) -type f 2>/dev/null | head -n 1)" ] || continue
  [ -z "$(find "$d" -maxdepth 0 -mtime "-$2")" ] || continue
  s="$(du -sh "$d" 2>/dev/null | cut -f1)"
  mv "$d" "$1/.agent-hub-old.$n" && rm -rf "$1/.agent-hub-old.$n" && echo "removed build folder ${d#"$1"/} ($s, unused for $2 days)"
done'
builds_clean() { # from proj idle, once a day
  local f name d v stamp="$HUB/builds.stamp"
  [ "$BUILD_DAYS" != 0 ] && [ -z "$(find "$stamp" -mmin -1440 2>/dev/null)" ] || return 0
  touch "$stamp"
  for f in "$HUB"/projects/*.env; do
    [ -f "$f" ] || continue
    name="$(basename "$f" .env)"
    for d in $(project_var "$name" BUILD_DIRS); do
      v="$(build_volume "$name" "$d")"; docker volume inspect "$v" >/dev/null 2>&1 || continue
      docker run --rm --network none -u root --entrypoint sh -v "$v:/build" "$(project_var "$name" IMAGE)" -c "$BUILD_CLEAN_SH" sh /build "$BUILD_DAYS" 2>/dev/null </dev/null \
        | sed "s/^/$(date '+%F %T') $name /" || true
    done
  done
}
