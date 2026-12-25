# A task's branch and folder afterwards: diff, close, clean.
#
#? Tasks
#?   proj diff <task>                            uncommitted changes, commits and diffstat of its branch
#?   proj close <task>                           back to the default branch / remove the worktree; keeps the branch
#?   proj clean [name] [--dry-run]               remove worktrees whose work is merged; keeps the branches

cmd_diff() {
  local d w base r b
  [ -n "${1:-}" ] || die "usage: proj diff <task>"
  d="$(task_dir "$1")"; w="$(meta "$d" WORKDIR)"; base="$(meta "$d" BASE)"
  if ! is_repo "$w"; then
    for r in "$w"/*/; do
      r="${r%/}"; is_repo "$r" || continue
      echo "== $(basename "$r") ($(git -C "$r" rev-parse --abbrev-ref HEAD))"
      git -C "$r" status --short
      git -C "$r" log --oneline --branches --not --remotes | head -5
    done
    echo; echo "open: code $(tilde "$w")"; echo "      vscode://vscode-remote/ssh-remote+macmini$w"
    return
  fi
  b="$(meta "$d" BRANCH)"; b="${b:-HEAD}"
  echo "== uncommitted (on $(git -C "$w" rev-parse --abbrev-ref HEAD))"; git -C "$w" status --short
  if [ -n "$base" ]; then
    echo "== commits since $base"; git -C "$w" log --oneline "$base..$b"
    echo "== diffstat $base...$b"; git -C "$w" diff --stat "$base...$b"
  fi
  echo
  echo "open: code $(tilde "$w")"
  echo "      vscode://vscode-remote/ssh-remote+macmini$w"
}

inner_worktree() { # inner_worktree <repo> <worktree>: another worktree inside it (a subagent's); git would delete it along
  git -C "$1" worktree list --porcelain | sed -n 's/^worktree //p' | while IFS= read -r p; do
    case "$p" in "$2"/*) [ ! -d "$p" ] || echo "$p" ;; esac
  done | head -1
}

worktree_used() { # worktree_used <worktree> <task dir>: last commit or checkout in it, or end of its task (epoch seconds)
  local g; g="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)"
  { stat -f %m "$g/logs/HEAD" 2>/dev/null; stat -f %m "$2/exit" 2>/dev/null; echo 0; } | sort -n | tail -1
}

in_use() { # in_use <worktree> <running tasks' folders, one per line>
  local w="$1" tw
  while IFS= read -r tw; do
    [ -n "$tw" ] || continue
    [ "$w" != "$tw" ] || return 0
    case "$tw" in "$w"/*) return 0 ;; esac
    # Below a running task's folder: its subagents' worktrees, but not the --worktree tasks next to it.
    case "$w" in "$tw"/*) case "/${w#"$tw"/}" in */.claude/worktrees/*) return 0 ;; */.worktrees/*) ;; *) return 0 ;; esac ;; esac
  done <<EOF2
$2
EOF2
  return 1
}

# Removes worktrees (tasks' and subagents') whose work is on the remote's default branch or is the head of a merged pull
# request. Keeps the branch. Never one in use, locked, with uncommitted changes, or with another worktree inside.
clean_repo() { # clean_repo <project> <repo> <unused hours> <1 = only show> <1 = say why others stay> <running tasks' folders>
  local project="$1" repo="$2" hours="$3" dry="$4" why="$5" busy="$6" list w locked d head main="" heads="" st b
  list="$(git -C "$repo" worktree list --porcelain | awk '
    /^worktree / { if (w != "") print l "\t" w; w = substr($0, 10); l = "-" } /^locked/ { l = "locked" } END { if (w != "") print l "\t" w }' \
    | grep -E '/(\.worktrees|\.claude/worktrees)/' | sort -t "$(printf '\t')" -k2 -r)" || return 0
  keep() { [ -z "$why" ] || echo "kept     $(tilde "$w"): $1"; }
  while IFS="$(printf '\t')" read -r locked w; do
    [ -d "$w" ] || continue
    case "$w" in "$repo"/*) ;; *) continue ;; esac
    d="$HUB/tasks/$project/$(basename "$w")"
    if [ "$locked" = locked ]; then keep "locked"; continue; fi
    if in_use "$w" "$busy"; then keep "a task is running"; continue; fi
    if [ $(( $(date +%s) - $(worktree_used "$w" "$d") )) -lt $(( hours * 3600 )) ]; then keep "used in the last ${hours}h"; continue; fi
    if ! st="$(git -C "$w" status --porcelain 2>/dev/null)" || [ -n "$st" ]; then keep "uncommitted changes"; continue; fi
    if [ -z "$dry" ] && [ -n "$(inner_worktree "$repo" "$w")" ]; then keep "holds another worktree"; continue; fi
    head="$(git -C "$w" rev-parse HEAD)"
    if [ -z "$main" ]; then   # the network only when something may go
      sync_origin "$repo" >/dev/null 2>&1 || true
      main="$(git -C "$repo" rev-parse -q --verify refs/remotes/origin/HEAD || git -C "$repo" rev-parse "refs/heads/$(default_branch "$repo")")" || return 0
      heads="$(cd "$repo" && GH_PROMPT_DISABLED=1 gh pr list --state merged --limit 300 --json headRefOid --jq '.[].headRefOid' 2>/dev/null </dev/null || true)"
    fi
    git -C "$repo" merge-base --is-ancestor "$head" "$main" 2>/dev/null \
      || printf '%s\n' "$heads" | grep -qxF "$head" || { keep "not merged"; continue; }
    if [ -n "$dry" ]; then echo "would remove $(tilde "$w")"; continue; fi
    b="$(git -C "$w" symbolic-ref -q --short HEAD || true)"
    git -C "$repo" worktree remove "$w" 2>/dev/null </dev/null || { keep "git refused"; continue; }
    if [ -f "$d/meta" ]; then
      [ -z "$b" ] || [ "$b" = "$(meta "$d" BRANCH)" ] || echo "BRANCH=$b" >> "$d/meta"   # the agent renamed it; reply needs the name
      touch "$d/closed"
    fi
    echo "removed  $(tilde "$w")${b:+ (branch $b kept)}"
  done <<EOF2
$list
EOF2
}

clean_project() { # clean_project <name> <unused hours> <dry> <why>
  local dir r t busy=""
  dir="$(project_var "$1" PROJECT_DIR)"; [ -d "$dir" ] || return 0
  dir="$(cd "$dir" && pwd -P)"
  for t in $(running_tasks "$1"); do busy="$busy$(meta "$t" WORKDIR)
"; done
  if is_repo "$dir"; then clean_repo "$1" "$dir" "$2" "$3" "$4" "$busy"; return; fi
  for r in "$dir"/*/; do r="${r%/}"; ! is_repo "$r" || clean_repo "$1" "$r" "$2" "$3" "$4" "$busy"; done
}

clean_auto() { # from proj idle: every 6 hours, so the network is not asked every 30 minutes
  local f stamp="$HUB/clean.stamp"
  [ "$CLEAN_HOURS" != 0 ] && [ -z "$(find "$stamp" -mmin -360 2>/dev/null)" ] || return 0
  touch "$stamp"
  for f in "$HUB"/projects/*.env; do
    [ ! -f "$f" ] || clean_project "$(basename "$f" .env)" "$CLEAN_HOURS" "" "" 2>/dev/null | sed "s/^/$(date '+%F %T') /" || true
  done
}

cmd_clean() { # proj clean [name] [--dry-run]
  local name="" dry="" f
  while [ $# -gt 0 ]; do
    case "$1" in --dry-run) dry=1 ;; -*) die "usage: proj clean [name] [--dry-run]" ;; *) name="$1" ;; esac; shift
  done
  if [ -n "$name" ]; then require_project "$name"; clean_project "$name" 0 "$dry" 1; return; fi
  for f in "$HUB"/projects/*.env; do [ ! -f "$f" ] || clean_project "$(basename "$f" .env)" 0 "$dry" 1; done
}

cmd_close() {
  local d w b in
  [ -n "${1:-}" ] || die "usage: proj close <task>"
  d="$(task_dir "$1")"
  [ "$(task_state "$d")" != running ] || die "$1 is still running"
  w="$(meta "$d" WORKDIR)"
  b="$(meta "$d" BRANCH)"
  case "$w" in
    */.worktrees/*)
      if [ -n "$b" ] && [ -d "$w" ]; then
        in="$(inner_worktree "$(dirname "$(dirname "$w")")" "$w")"
        [ -z "$in" ] || die "another worktree is inside it: $(tilde "$in"). Check it and remove it first (git worktree remove)"
        # Refuses on uncommitted changes, so nothing is lost; the branch stays.
        git -C "$(dirname "$(dirname "$w")")" worktree remove "$w" \
          || die "worktree has uncommitted changes; commit or discard them first"
        echo "removed worktree $(tilde "$w") (branch $b kept)"
      fi ;;
    *)
      # Checkout task: deletes nothing; leaves the checkout alone unless it is clean and still on the task branch.
      if [ -n "$b" ] && [ "$(git -C "$w" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "$b" ]; then
        if [ -z "$(git -C "$w" status --porcelain)" ]; then
          git -C "$w" switch -q "$(meta "$d" BASE)"
          echo "$(tilde "$w") back on $(meta "$d" BASE) (branch $b kept)"
        else
          echo "$(tilde "$w") has uncommitted changes; staying on $b"
        fi
      fi ;;
  esac
  touch "$d/closed"
}
