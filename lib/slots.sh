# Room on the Claude accounts for one more task, and the queue of tasks that wait for it.
#
#? Tasks
#?   proj queue [rm <id>]                        tasks waiting for room (proj task|reply --queue); rm: take one out
#
# Hub chats do not know of each other, so proj counts for all of them: per account LARGE_SLOTS large tasks at a time, and
# no start when the 5-hour or 7-day limit would pass USAGE_PLAN_MAX with what the running tasks and the new one are still
# likely to use (median of past tasks of that size). A task without --account goes to the account that is then used least. Checking and taking the place happen under one lock.
#   $HUB/slots/lock          symlink to the pid of the proj that is checking (macOS has no flock)
#   $HUB/slots/r.<pid>       "<account> <size> <project> [task]": a place taken by a proj that has not started its task yet
#   $HUB/usage/history.tsv   per finished task: id, account, size, start, end, share of the 5-hour and 7-day limit it used
#   $HUB/queue/<id>/         args, account ("any": the one with the most room), prompt, state (queued | started <task> | failed), out (last answer)

busy() { echo "proj: $*" >&2; exit 75; }   # refused for now: --queue tries again (EX_TEMPFAIL)

valid_size() { case "${1:-}" in small|large) ;; *) die "--size takes small or large" ;; esac; }

model_size() { case "$1" in *opus*) echo large ;; *) echo small ;; esac; }   # model_size <model>: the default size

task_size() { # task_size <task dir>
  local s m; s="$(meta "$1" SIZE)"
  if [ -z "$s" ]; then m="$(meta "$1" MODEL)"; s="$(model_size "${m:-$(project_var "$(meta "$1" PROJECT)" MODEL 2>/dev/null || true)}")"; fi
  echo "$s"
}

large_slots() { # large_slots <account>: LARGE_SLOTS is a number for every account, <alias>=<n> for one: "1 sosin=2"
  local w n=1 own=""
  for w in $LARGE_SLOTS; do case "$w" in "$1="*) own="${w#*=}" ;; *=*) ;; *) n="$w" ;; esac; done
  n="${own:-$n}"; case "$n" in ''|*[!0-9]*) n=1 ;; esac
  echo "$n"
}

PLAN_TOP=0.98   # no setting and no --over-limit goes above: tasks may use more than expected, and the hub needs an account too
plan_max() { # plan_max <account>: USAGE_PLAN_MAX is the ceiling for every account, <alias>=<n> for one: "0.90 sosin=0.98"
  local w n=0.90 own=""
  for w in $USAGE_PLAN_MAX; do case "$w" in "$1="*) own="${w#*=}" ;; *=*) ;; *) n="$w" ;; esac; done
  [ -z "${1:-}" ] || [ -z "${OVER_LIMIT:-}" ] || own="$PLAN_TOP"   # proj task --over-limit
  printf '%s %s\n' "${own:-$n}" "$n" | awk -v top="$PLAN_TOP" '{ m = ($1 ~ /^[0-9.]+$/ && $1 > 0) ? $1 : 0.90; if ($1 != $2 && m > top) m = top; print m }'
}

accounts_ready() { local d; for d in "$HUB"/accounts/*/; do [ ! -s "$d/claude.token" ] || basename "$d"; done; }

# --- what tasks use --------------------------------------------------------------

log_usage() { # log_usage <task dir>: "<5h> <7d>", the share of the limits its run(s) added; nothing when the log has no limits
  # A window that was reset on the way counts from 0 again.
  { task_log "$1" || true; } | env LC_ALL=C grep -F '"rate_limit_event"' | jq -nr '
    reduce (inputs | .rate_limit_info.unifiedWindows? // empty | to_entries[]) as $e ({};
      $e.value as $v | .[$e.key] as $o
      | .[$e.key] = {r: $v.resetsAt, u: $v.utilization, n: (if $o == null then 0
          elif $o.r == $v.resetsAt then $o.n + ([$v.utilization - $o.u, 0] | max) else $o.n + $v.utilization end)})
    | if . == {} then empty else "\(.five_hour.n // 0) \(.seven_day.n // 0)" end' 2>/dev/null || true
}

usage_history() { # usage_history <max>: adds finished tasks not in the history yet, at most <max>, newest first
  # Each log is read once. Codex tasks and tasks that changed accounts say nothing about one account's use.
  local h="$HUB/usage/history.tsv" d id u n=0 a
  mkdir -p "$HUB/usage"; [ -f "$h" ] || : > "$h"
  for d in $(ls -d "$HUB"/tasks/*/*/exit 2>/dev/null | sed 's#/exit$##' | awk -F/ '{print $NF "\t" $0}' | sort -r \
    | awk -F '\t' 'FILENAME != "-" { done[$1 "\t" $5] = 1; ids[$1] = 1; next } !($1 in ids) { print $2 }' "$h" -); do
    [ "$n" -lt "$1" ] || break
    id="$(basename "$d")"; case "$id" in [0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]-*) ;; *) continue ;; esac
    [ -f "$d/meta" ] || continue
    n=$((n + 1)); a="$(sed -n 's/^ACCOUNT=//p' "$d/meta" | sort -u)"; u=""
    [ "$(meta "$d" AGENT)" = codex ] || case "$a" in ''|*$'\n'*) ;; *) u="$(log_usage "$d")" ;; esac
    # "-": read, nothing to learn. A later reply does not change the line.
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$(printf '%s' "$a" | tr '\n' ',')" "$(task_size "$d")" \
      "$(printf '%s' "$id" | cut -c1-6,8-13)" "$(stat -f %Sm -t %y%m%d%H%M%S "$d/exit" 2>/dev/null)" "${u:--}" | tr ' ' '\t' >> "$h"
  done
}

typical_use() { # typical_use <account> <size> [high]: "<5h> <7d>", medians (high: 90th percentiles) of the last 30 tasks of that size that ran alone on
  # their account (the limit's rise is then theirs). From this account, else from all; fewer than 5: nothing.
  [ -s "$HUB/usage/history.tsv" ] || return 0
  sort -r "$HUB/usage/history.tsv" | awk -F '\t' -v a="$1" -v s="$2" -v high="${3:-}" '
    function median(v, n,   i, j, t) { for (i = 2; i <= n; i++) { t = v[i]; for (j = i - 1; j && v[j] > t; j--) v[j + 1] = v[j]; v[j + 1] = t }
      if (high != "") return v[int(n * 0.9 + 0.999)]
      return n % 2 ? v[(n + 1) / 2] : (v[n / 2] + v[n / 2 + 1]) / 2 }
    NR <= 2000 { n++; acc[n] = $2; size[n] = $3; from[n] = $4; to[n] = $5; h[n] = $6; w[n] = $7 }
    END {
      for (i = 1; i <= n; i++) {
        if (size[i] != s || h[i] == "-" || (own >= 30 && all >= 30)) continue
        alone = 1
        for (j = 1; j <= n && alone; j++) if (j != i && acc[j] == acc[i] && from[j] <= to[i] && to[j] >= from[i]) alone = 0
        if (!alone) continue
        if (all < 30) { all++; ah[all] = h[i] + 0; aw[all] = w[i] + 0 }
        if (acc[i] == a && own < 30) { own++; oh[own] = h[i] + 0; ow[own] = w[i] + 0 }
      }
      if (own >= 5) print median(oh, own), median(ow, own); else if (all >= 5) print median(ah, all), median(aw, all)
    }'
}

# --- places ----------------------------------------------------------------------

slot_lock() { # one proj at a time checks and takes a place; a lock whose proj is gone is broken
  local l="$HUB/slots/lock" p i=0
  mkdir -p "$HUB/slots"
  until ln -s "$$" "$l" 2>/dev/null; do
    p="$(readlink "$l" 2>/dev/null || true)"
    if [ -n "$p" ] && ! kill -0 "$p" 2>/dev/null && mkdir "$l.break" 2>/dev/null; then
      # Only one breaks it, and only while it is still the dead one's.
      [ "$(readlink "$l" 2>/dev/null || true)" != "$p" ] || rm -f "$l"
      rmdir "$l.break"; continue
    fi
    [ -z "$(find "$l.break" -prune -mmin +1 2>/dev/null)" ] || rmdir "$l.break" 2>/dev/null || true
    i=$((i + 1)); [ "$i" -lt 600 ] || busy "another proj has been starting a task for a minute (pid ${p:-?}); try again"
    sleep 0.1
  done
}
slot_unlock() { [ "$(readlink "$HUB/slots/lock" 2>/dev/null || true)" != "$$" ] || rm -f "$HUB/slots/lock"; }

slot_users() { # slot_users: "<account> <size> <project> <task|->" of every running task and every place taken by another proj
  local d f p line id seen=" "
  for d in $(running_tasks); do
    echo "$(run_account "$d") $(task_size "$d") $(basename "$(dirname "$d")") $(basename "$d")"; seen="$seen$(basename "$d") "
  done
  for f in "$HUB"/slots/r.*; do
    [ -f "$f" ] || continue
    p="${f##*.}"; [ "$p" != "$$" ] || continue
    line="$(cat "$f" 2>/dev/null || true)"; id="$(printf '%s' "$line" | awk '{print $4}')"
    # With a task: its container needs a moment to write the pid. Without: as long as that proj lives.
    if [ -n "$id" ]; then
      if [ -z "$(find "$f" -mmin -1 2>/dev/null)" ]; then rm -f "$f"; continue; fi
      case "$seen" in *" $id "*) continue ;; esac
      [ -z "$(ls "$HUB"/tasks/*/"$id"/exit 2>/dev/null)" ] || continue
    elif ! kill -0 "$p" 2>/dev/null; then rm -f "$f"; continue; fi
    printf '%s %s\n' "$line" "$([ -n "$id" ] || echo -)"
  done
}

short_usage() { usage_line "$1" | sed 's/  *$//'; }

expected() { # expected <account> <size> <slot_users output> [high]: "<window> <used now> <used with the running tasks and this one> <reset> <status>"
  local a="$1" size="$2" mine need="" id s use got w u r st n
  mine="$(printf '%s\n' "$3" | awk -v a="$1" '$1 == a')"
  while read -r _ s _ id; do   # what the running ones are still likely to use
    [ -n "$id" ] || continue
    use="$(typical_use "$a" "$s" "${4:-}")"; [ -n "$use" ] || continue
    got=""; [ "$id" = - ] || got="$(log_usage "$(task_dir "$id")")"
    need="$need$use ${got:-0 0}
"
  done <<EOF
$mine
EOF
  use="$(typical_use "$a" "$size" "${4:-}")"; [ -z "$use" ] || need="$need$use 0 0
"
  while read -r w u r st; do
    case "$w" in '') continue ;; five_hour) n=1 ;; seven_day) n=2 ;; *) n=0 ;; esac
    printf '%s' "$need" | awk -v n="$n" -v w="$w" -v u="$u" -v r="$r" -v st="$st" \
      '{ d = n ? $n - $(n + 2) : 0; if (d > 0) t += d } END { printf "%s %s %.4f %s %s\n", w, u, u + t, r, st }'
  done <<EOF
$(usage_windows "$a")
EOF
}

room() { # room <account> <size> <slot_users output>: why the account cannot take the task now; nothing when it can
  local a="$1" size="$2" users="$3" held n w u t r st max plan hard h high=""
  held="$(printf '%s\n' "$users" | awk -v a="$a" '$1 == a && $2 == "large" {print $4 " (" $3 ")"}')"
  n="$(printf '%s' "$held" | grep -c . || true)"
  if [ "$size" = large ] && [ "$n" -ge "$(large_slots "$a")" ]; then
    echo "a large task is already running there: $(printf '%s' "$held" | paste -sd, - | sed 's/,/, /g')"; return
  fi
  # An account that nothing runs on and that is hardly used has no more room later: never wait for it.
  if [ -z "$(printf '%s\n' "$users" | awk -v a="$a" '$1 == a')" ] \
    && [ -z "$(usage_windows "$a" | awk '$4 == "rejected" || $2 >= 0.2')" ]; then return; fi
  # Above the usual ceiling: with what a task needs at most rather than on average, and only once that is known.
  plan="$(plan_max "$a")"; hard="$USAGE_MAX"
  if awk -v p="$plan" -v d="$(plan_max '')" 'BEGIN { exit !(p > d) }'; then
    if [ -n "$(typical_use "$a" "$size")" ]; then high=high; hard="$plan"; else plan="$(plan_max '')"; fi
  fi
  while read -r w u t r st; do
    [ -n "$w" ] || continue
    # Other windows (one model's weekly limit) are not planned with. allowed_warning (sent from ~75%) still works.
    h="$hard"; case "$w" in five_hour) w=5-hour max="$plan" ;; seven_day) w=7-day max="$plan" ;; *) max="$USAGE_MAX" h="$USAGE_MAX" ;; esac
    if [ "$st" = rejected ] || awk -v u="$u" -v t="$t" -v m="$max" -v h="$h" 'BEGIN { exit !(t > m + 1e-9 || u >= h) }'; then
      awk -v w="$w" -v u="$u" -v t="$t" -v m="$max" -v r="$(date -r "$r" '+%m/%d %H:%M')" \
        'BEGIN { printf "its %s limit is at %.0f%%, with the tasks about %.0f%% (limit %.0f%%), reset %s\n", w, u * 100, t * 100, m * 100, r }'
      return
    fi
  done <<EOF
$(expected "$a" "$size" "$users" "$high")
EOF
}

best_account() { # best_account <size> <slot_users output> [accounts to take last] [accounts to leave out]: the one with room that is used least after this task
  local a x
  for a in $(accounts_ready); do
    case " ${4:-} " in *" $a "*) continue ;; esac
    [ -z "$(room "$a" "$1" "$2")" ] || continue
    x=0; case " ${3:-} " in *" $a "*) x=10 ;; esac   # not inside $(…): bash 3.2 cannot parse case there
    printf '%s %s %s\n' "$(expected "$a" "$1" "$2" | awk -v x="$x" \
      '$3 > m { m = $3 } END { printf "%.4f", m + x }')" "$(printf '%s\n' "$2" | awk -v a="$a" '$1 == a { n++ } END { print n + 0 }')" "$a"
  done | env LC_ALL=C sort -k1,1n -k2,2n -k3 | head -1 | cut -d' ' -f3
}

free_accounts() { # free_accounts <not this one> <size> <slot_users output>: the ways out of a refusal
  local o free=""
  for o in $(accounts_ready); do
    [ "$o" = "$1" ] || [ -n "$(room "$o" "$2" "$3")" ] || free="$free
  $o  $(short_usage "$o")"
  done
  printf 'Free accounts:%s\nUse one (--account <alias>), or --queue: it starts by itself once there is room' "${free:- none}"
}

PLACE_ACCOUNT=""   # set by take_place
queue_before() { # ids of the waiting tasks that were queued before this start: all of them, unless it comes from the queue itself
  local id
  # The runner of an older proj (still running after a git pull) does not say which one it starts.
  [ -n "${AGENT_HUB_QUEUE_ID:-}" ] || [ "$(readlink "$HUB/queue/runner" 2>/dev/null || true)" != "$PPID" ] || return 0
  for id in $(queue_waiting); do
    [ -n "${AGENT_HUB_QUEUE_ID:-}" ] && ! [[ "$id" < "$AGENT_HUB_QUEUE_ID" ]] || echo "$id"
  done
}
queue_ahead() { # "<account|any|all> <id>": the ones before this start that wait for room there, by their last refusal ("all": MAX_TASKS)
  local id out
  for id in $(queue_before); do
    out="$HUB/queue/$id/out"
    if grep -qE '^proj: (MAX_TASKS=|q[0-9-]+ goes first: all )' "$out" 2>/dev/null; then echo "all $id"
    elif grep -qE '^proj: (no room|q[0-9-]+ goes first: room )' "$out" 2>/dev/null; then echo "$(cat "$HUB/queue/$id/account") $id"; fi
  done
}
queue_first() { # queue_first <id> <what it waits for>: refuses this start, since that one was queued earlier
  queue_kick   # the runner may be gone: then nobody would ever start it
  busy "$1 goes first: $2 is what it has been waiting for (proj queue). It starts by itself; add --queue to wait behind it, or take it out: proj queue rm $1"
}

take_place() { # take_place <account|codex:<name>|""> <size> <project>: takes a place for the task about to start, or says why not
  # (exit 75). Without an account: on the one with the most room. launch asks again for the same start: the place is there.
  local want="$1" size="$2" a="" users why="" asked=" " last="" ahead held first
  if [ -n "$want" ] && [ "$(cat "$HUB/slots/r.$$" 2>/dev/null || true)" = "$want $size $3" ]; then PLACE_ACCOUNT="$want"; return; fi
  ahead="$(queue_ahead)"
  first="$(printf '%s\n' "$ahead" | awk '$1 == "all" { print $2; exit }')"; [ -z "$first" ] || queue_first "$first" "all $MAX_TASKS places (MAX_TASKS)"
  first="$(printf '%s\n' "$ahead" | awk -v a="$want" 'a !~ /^codex:/ && ($1 == "any" || $1 == a) { print $2; exit }')"
  [ -z "$first" ] || queue_first "$first" "room on ${want:-any account}"
  held="$(printf '%s\n' "$ahead" | awk '{ print $1 }' | tr '\n' ' ')"
  case "$want" in '') [ -n "$(accounts_ready)" ] || die "no Claude account: proj account add <alias> (in a terminal)" ;;
    codex:*) ;; *) usage_fresh "$want" || usage_probe "$want" ;; esac
  while :; do
    slot_lock
    users="$(slot_users)"
    if [ "$(printf '%s' "$users" | grep -c . || true)" -ge "$MAX_TASKS" ]; then
      slot_unlock; busy "MAX_TASKS=$MAX_TASKS tasks already running (proj status); or add --queue"
    fi
    case "$want" in
      '') a="$(best_account "$size" "$users" "$last" "$held")" ;;
      codex:*) a="$want" ;;
      *) a="$want"; why="$(room "$a" "$size" "$users")" ;;
    esac
    # Only the chosen one is asked for newer limits (not under the lock), then the choice is made again. An account that
    # does not answer (token expired?) looks unused: it comes last.
    if [ -z "$want" ] && [ -n "$a" ] && ! usage_fresh "$a"; then
      case "$asked" in *" $a "*) ;; *)
        slot_unlock; usage_probe "$a"; asked="$asked$a "; usage_fresh "$a" || last="$last $a"; continue ;;
      esac
    fi
    break
  done
  [ -z "$a" ] || [ -n "$why" ] || { printf '%s %s %s\n' "$a" "$size" "$3" > "$HUB/slots/r.$$"; PLACE_ACCOUNT="$a"; }
  slot_unlock
  [ -n "$a" ] || busy "no room for a $size task on any account:
$(for a in $(accounts_ready); do why="$(room "$a" "$size" "$users")"; printf '  %s  %s\n' "$a" "${why:-kept for a task that waits longer (proj queue)}"; done)
Add --queue: it starts by itself once there is room"
  [ -n "$why" ] || return 0
  busy "no room for a $size task on account $a: $why
  $a  $(short_usage "$a")
$(free_accounts "$a" "$size" "$users")"
}

place_started() { # place_started <task>: the place is that task's from now on
  [ ! -f "$HUB/slots/r.$$" ] || printf '%s %s\n' "$(cut -d' ' -f1-3 "$HUB/slots/r.$$")" "$1" > "$HUB/slots/r.$$.new"
  [ ! -f "$HUB/slots/r.$$.new" ] || mv "$HUB/slots/r.$$.new" "$HUB/slots/r.$$"
}

# --- queue -----------------------------------------------------------------------

queue_state() { cat "$HUB/queue/$1/state" 2>/dev/null || true; }

queue_try() { # queue_try <id>: runs the command as given, without --queue. 0 started, 75 still waiting, else failed
  local q="$HUB/queue/$1" a rc=0
  set --
  while IFS= read -r a; do set -- "$@" "$a"; done < "$q/args"
  # out is replaced at once: other starts read it to see what this one waits for.
  AGENT_HUB_QUEUE_ID="${q##*/}" "$REPO_DIR/bin/proj" "$@" - < "$q/prompt" > "$q/out.new" 2>&1 || rc=$?
  mv -f "$q/out.new" "$q/out"
  case "$rc" in
    0) echo "started $(sed -nE 's/^([0-9]{6}-[0-9]{6}-[0-9]{4}) started .*/\1/p' "$q/out" | tail -1)" > "$q/state" ;;
    75) ;;
    *) echo failed > "$q/state" ;;
  esac
  return "$rc"
}

queue_add() { # queue_add <account|any> <prompt> <task|reply> <args without --queue>...: starts it now if there is room, else keeps it
  local id q acct="$1" rc=0
  while id="q$(date +%y%m%d-%H%M%S)-$(printf '%04d' $((RANDOM % 10000)))"; do mkdir -p "$HUB/queue"; ! mkdir "$HUB/queue/$id" 2>/dev/null || break; done
  q="$HUB/queue/$id"
  printf '%s\n' "$2" > "$q/prompt"; printf '%s\n' "$acct" > "$q/account"; shift 2; printf '%s\n' "$@" > "$q/args"
  queue_try "$id" || rc=$?
  cat "$q/out"
  if [ "$rc" = 75 ]; then
    echo queued > "$q/state"; queue_kick
    echo "queued as $id: it starts by itself once there is room. proj wait $id · proj queue rm $id"; return
  fi
  rm -rf "$q"; return "$rc"
}

queue_waiting() { local q; for q in "$HUB"/queue/q*/; do [ ! -f "$q/state" ] || [ "$(cat "$q/state")" != queued ] || basename "$q"; done; }

queue_kick() { # starts the runner when something waits and none runs. A restart of the Mac ends it: proj idle calls this too
  local p; [ -n "$(queue_waiting)" ] || return 0
  p="$(readlink "$HUB/queue/runner" 2>/dev/null || true)"
  [ -z "$p" ] || ! kill -0 "$p" 2>/dev/null || return 0
  ( trap '' HUP; nohup "$REPO_DIR/bin/proj" queue run >> "$HUB/queue/run.log" 2>&1 </dev/null & )
}

queue_run() { # the runner: tries the waiting tasks in order until none is left. Costs no tokens except usage_probe (USAGE_STALE)
  local l="$HUB/queue/runner" p id
  p="$(readlink "$l" 2>/dev/null || true)"; [ -z "$p" ] || kill -0 "$p" 2>/dev/null || rm -f "$l"
  ln -s "$$" "$l" 2>/dev/null || return 0
  trap '[ "$(readlink "$HUB/queue/runner")" != "$$" ] || rm -f "$HUB/queue/runner"' EXIT
  while [ -n "$(queue_waiting)" ]; do
    for id in $(queue_waiting); do
      queue_try "$id" || true   # the order is kept by take_place and cmd_task (queue_ahead), for these and for direct starts
      [ "$(queue_state "$id")" = queued ] || echo "$(date '+%F %T') $id $(queue_state "$id")"
    done
    [ -z "$(queue_waiting)" ] || sleep "$QUEUE_POLL"
  done
}

queue_folder() { # queue_folder <project> <repo folder|"">: the first one before this start that waits for that checkout
  local id q
  for id in $(queue_before); do
    q="$HUB/queue/$id"
    [ "$(sed -n 1,2p "$q/args" | paste -sd' ' -)" = "task $1" ] && [ "$(sed -n '/^--repo$/{n;p;q;}' "$q/args")" = "$2" ] || continue
    ! grep -qE '^proj: (task .* is already working in|q[0-9-]+ goes first: the checkout )' "$q/out" 2>/dev/null || { echo "$id"; return; }
  done
}
queue_tasks() { # "<project> <id> <account|any> <size>" of every waiting task
  local id q name d size model
  for id in $(queue_waiting); do
    q="$HUB/queue/$id"; name="$(sed -n 2p "$q/args")"
    size="$(sed -n '/^--size$/{n;p;q;}' "$q/args")"; model="$(sed -n '/^--model$/{n;p;q;}' "$q/args")"
    if [ "$(sed -n 1p "$q/args")" = reply ]; then
      d="$(ls -d "$HUB"/tasks/*/"$name" 2>/dev/null | head -1)"; [ -n "$d" ] || continue
      name="$(basename "$(dirname "$d")")"; [ -n "$size" ] || size="$(task_size "$d")"
    fi
    [ -n "$size" ] || size="$(model_size "${model:-$(project_var "$name" MODEL 2>/dev/null || true)}")"
    echo "$name $id $(cat "$q/account") $size"
  done
}
queue_lines() { # what waits, one line each, and what failed to start in the last day
  local q s
  for q in "$HUB"/queue/q*/; do
    s="$(queue_state "$(basename "$q")")"
    case "$s" in queued) ;; failed) [ -n "$(find "$q/state" -mtime -1 2>/dev/null)" ] || continue ;; *) continue ;; esac
    printf '%s  %s  %s  account %s  %s\n' "$(basename "$q")" "$s" "$(sed -n 1,2p "$q/args" | paste -sd' ' -)" "$(cat "$q/account")" \
      "$(if [ "$s" = failed ]; then head -1 "$q/out"; else head -1 "$q/prompt"; fi | cut -c1-80)"
  done
}

queue_wait() { # queue_wait <id> <timeout s>: waits until it starts, then sets QUEUE_TASK and QUEUE_LEFT; 3 on timeout
  local waited=0 s
  while :; do
    s="$(queue_state "$1")"
    case "$s" in started*) QUEUE_TASK="${s#started }"; QUEUE_LEFT=$(($2 - waited)); return 0 ;; queued) ;; *) return 1 ;; esac
    [ "$waited" -lt "$2" ] || return 3
    queue_kick; sleep 5; waited=$((waited + 5))
  done
}

queue_clean() { # from proj idle: entries that started or failed more than 7 days ago
  local q
  for q in "$HUB"/queue/q*/; do
    [ -f "$q/state" ] && [ "$(cat "$q/state")" != queued ] && [ -n "$(find "$q/state" -mtime +7 2>/dev/null)" ] || continue
    rm -rf "$q"
  done
}

cmd_queue() { # proj queue | rm <id> | run (internal)
  case "${1:-}" in
    '') queue_lines | grep . || echo "nothing waits" ;;
    run) queue_run ;;
    rm)
      case "${2:-}" in q[0-9]*) valid_name "$2" ;; *) false ;; esac && [ -d "$HUB/queue/$2" ] || die "usage: proj queue rm <id> (proj queue)"
      [ "$(queue_state "$2")" = queued ] || die "$2 no longer waits ($(queue_state "$2"))"
      rm -rf "$HUB/queue/$2"; echo "$2 taken out" ;;
    *) die "usage: proj queue [rm <id>]" ;;
  esac
}
