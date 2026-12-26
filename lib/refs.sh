# Reference repos (read-only clones agents may look into), and the harness pull before a task.
#
#? Project settings
#?   proj ref ls [name] | update [repo]          reference repos (pulled before each task)
#?   proj ref add <name> <owner/repo|URL> | rm <name> <repo>   mount one read-only at /refs/<repo>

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
