# A task's branch, folder and logs afterwards: diff, close, clean.
#
#? Tasks
#?   proj diff <task>                            uncommitted changes, commits and diffstat of its branch
#?   proj close <task>                           back to the default branch / remove the worktree; keeps the branch
#?   proj clean [name] [--dry-run]               remove worktrees whose work is merged (keeps the branches); compress logs and
#?                                               delete sessions of tasks ended LOG_DAYS ago (30); rotate heavy.log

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

worktree_tasks() { grep -lxF "WORKDIR=$2" "$HUB/tasks/$1"/*/meta 2>/dev/null | sed 's,/meta$,,' || true; }   # worktree_tasks <project> <worktree>: --from tasks share one

worktree_used() { # worktree_used <worktree> <project>: last commit or checkout in it, or end of a task there (epoch seconds)
  local g; g="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)"
  { stat -f %m "$g/logs/HEAD" 2>/dev/null; worktree_tasks "$2" "$1" | while IFS= read -r t; do stat -f %m "$t/exit" 2>/dev/null || true; done; echo 0; } | sort -n | tail -1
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
    if [ "$locked" = locked ]; then keep "locked"; continue; fi
    if in_use "$w" "$busy"; then keep "a task is running"; continue; fi
    if [ $(( $(date +%s) - $(worktree_used "$w" "$project") )) -lt $(( hours * 3600 )) ]; then keep "used in the last ${hours}h"; continue; fi
    if ! st="$(git -C "$w" status --porcelain 2>/dev/null)" || [ -n "$st" ]; then
      # Never removed. Asked whether it is merged only to list it: nobody else would look at those changes again.
      if [ -z "$why" ] || [ -z "$st" ]; then keep "uncommitted changes"; continue; fi
    fi
    if [ -z "$st" ] && [ -z "$dry" ] && [ -n "$(inner_worktree "$repo" "$w")" ]; then keep "holds another worktree"; continue; fi
    head="$(git -C "$w" rev-parse HEAD)"
    if [ -z "$main" ]; then   # the network only when something may go
      sync_origin "$repo" >/dev/null 2>&1 || true
      main="$(git -C "$repo" rev-parse -q --verify refs/remotes/origin/HEAD || git -C "$repo" rev-parse "refs/heads/$(default_branch "$repo")")" || return 0
      heads="$(cd "$repo" && GH_PROMPT_DISABLED=1 gh pr list --state merged --limit 300 --json headRefOid --jq '.[].headRefOid' 2>/dev/null </dev/null || true)"
    fi
    git -C "$repo" merge-base --is-ancestor "$head" "$main" 2>/dev/null \
      || printf '%s\n' "$heads" | grep -qxF "$head" || { keep "$([ -n "$st" ] && echo "uncommitted changes" || echo "not merged")"; continue; }
    if [ -n "$st" ]; then
      keep "merged, but with uncommitted changes"
      printf '%s\n' "$st" | awk 'NR <= 10 { print "           " $0 } END { if (NR > 10) print "           and " NR - 10 " more" }'
      continue
    fi
    if [ -n "$dry" ]; then echo "would remove $(tilde "$w")"; continue; fi
    b="$(git -C "$w" symbolic-ref -q --short HEAD || true)"
    git -C "$repo" worktree remove "$w" 2>/dev/null </dev/null || { keep "git refused"; continue; }
    worktree_tasks "$project" "$w" | while IFS= read -r d; do
      [ -z "$b" ] || [ "$b" = "$(meta "$d" BRANCH)" ] || echo "BRANCH=$b" >> "$d/meta"   # the agent renamed it; reply needs the name
      touch "$d/closed"
    done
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

# Claude Code's files of one session: <cwd folder>/<id>.jsonl and <cwd folder>/<id>/ (subagents, long outputs). Never the
# cwd folder with something else in it: all checkout tasks of a project share one, and it holds the project's memory.
session_files() { # session_files <project> <session id>
  case "$2" in ''|*[!A-Za-z0-9-]*) return 0 ;; esac   # from a file the container writes
  [ ! -d "$HUB/sessions/$1" ] || find "$HUB/sessions/$1" -mindepth 2 -maxdepth 2 \( -name "$2" -type d -o -name "$2.jsonl" -type f \)
}

archive_task() { # archive_task <task dir> <1 = only show>: log.jsonl → log.jsonl.gz, its session files deleted. No reply after that
  local d="$1" p s f state context
  p="$(basename "$(dirname "$d")")"
  [ -f "$d/exit" ] && [ -s "$d/log.jsonl" ] && [ ! -L "$d/log.jsonl" ] && [ ! -L "$d/meta" ] && [ ! -e "$d/log.jsonl.gz" ] || return 0
  if [ -n "$2" ]; then echo "would archive $p/$(basename "$d") ($(( $(wc -c < "$d/log.jsonl") / 1024 )) KB log, $(session_ids "$d" | while IFS= read -r s; do session_files "$p" "$s"; done | grep -c . || true) session files or folders)"; return; fi
  # Noted in meta, so that proj status does not unpack every old log. Its time stays: proj idle takes a new file for activity.
  state="$(task_state "$d")"; context="$(task_context "$d")"
  printf 'STATE=%s\nCONTEXT=%s\n' "$state" "$context" >> "$d/meta"; touch -r "$d/exit" "$d/meta"
  session_ids "$d" | while IFS= read -r s; do session_files "$p" "$s"; done | while IFS= read -r f; do
    rm -rf "$f"; rmdir "$(dirname "$f")" 2>/dev/null || true
  done
  gzip "$d/log.jsonl" </dev/null && echo "archived $p/$(basename "$d")"
}

HEAVY_LOG_MAX=5000000   # bytes, some 30,000 commands
archive_logs() { # archive_logs <project|"*"> <1 = only show>: also projects removed with proj rm, whose task records stay
  local t e f
  if [ "$LOG_DAYS" != 0 ]; then
    for t in "$HUB"/tasks/$1/; do
      [ ! -d "$t" ] || find "${t%/}" -mindepth 2 -maxdepth 2 -name exit -type f -mmin +$((LOG_DAYS * 1440))
    done | while IFS= read -r e; do archive_task "$(dirname "$e")" "$2" </dev/null || true; done
  fi
  # One older file is kept. Writers open the log anew for each line (image/heavy), so a rename is safe.
  for f in "$HUB"/tasks/$1/heavy.log; do
    [ -f "$f" ] && [ "$(wc -c < "$f")" -gt "$HEAVY_LOG_MAX" ] || continue
    if [ -n "$2" ]; then echo "would rotate $(tilde "$f")"; else mv -f "$f" "$f.1" && echo "rotated  $(tilde "$f")"; fi
  done
}

clean_auto() { # from proj idle: every 6 hours, so the network is not asked every 30 minutes
  local f stamp="$HUB/clean.stamp"
  [ -z "$(find "$stamp" -mmin -360 2>/dev/null)" ] || return 0
  touch "$stamp"
  if [ "$CLEAN_HOURS" != 0 ]; then
    for f in "$HUB"/projects/*.env; do
      [ ! -f "$f" ] || clean_project "$(basename "$f" .env)" "$CLEAN_HOURS" "" "" 2>/dev/null | sed "s/^/$(date '+%F %T') /" || true
    done
  fi
  archive_logs "*" "" 2>/dev/null | sed "s/^/$(date '+%F %T') /" || true
}

cmd_clean() { # proj clean [name] [--dry-run]
  local name="" dry="" f
  while [ $# -gt 0 ]; do
    case "$1" in --dry-run) dry=1 ;; -*) die "usage: proj clean [name] [--dry-run]" ;; *) name="$1" ;; esac; shift
  done
  if [ -n "$name" ]; then require_project "$name"; clean_project "$name" 0 "$dry" 1; archive_logs "$name" "$dry"; return; fi
  for f in "$HUB"/projects/*.env; do [ ! -f "$f" ] || clean_project "$(basename "$f" .env)" 0 "$dry" 1; done
  archive_logs "*" "$dry"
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
        in="$(folder_users "$w" "$d" | head -1)"; [ -z "$in" ] || die "task $in works in $(tilde "$w")"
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
        in="$(switch_blocked "$w" "$(meta "$d" BASE)")"
        if [ -z "$in" ]; then
          git -C "$w" switch -q "$(meta "$d" BASE)"
          echo "$(tilde "$w") back on $(meta "$d" BASE) (branch $b kept)"
        else
          echo "$(tilde "$w") has $in; staying on $b"
        fi
      fi ;;
  esac
  touch "$d/closed"
}
