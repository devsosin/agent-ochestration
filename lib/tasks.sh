# Tasks: start, resume, wait, look at them.
# Task state is files only; see the comment above task_dir.
#
#? Tasks
#?   proj task <name> [options] <prompt...|->    new task on a new branch agent/<id> (- reads the prompt from stdin)
#?       --repo <folder>          a workspace's repo (without it: the workspace root)
#?       --worktree               run in .worktrees/<id>, in parallel with the checkout's task
#?       --from <task|branch>     new session on top of that branch; when it is to have a worktree, that task's own if free
#?       --model <model>          opus|sonnet|haiku or a full name, for this task and its replies
#?       --account <alias>        account of this task and its replies (default: the one with the most room)
#?       --size small|large       how much of the account's limits it needs (default: large for opus, else small)
#?       --over-limit             this task may take the account up to 98%, not only to USAGE_PLAN_MAX: only when the owner asks
#?       --queue                  no room now: wait and start by itself (proj queue)
#?       --merge                  the user asked to merge: lifts the merge guard
#?       --codex                  Codex does the task, not Claude (not with --merge, --size, --over-limit, --queue); --model takes a Codex model
#?       --effort <level>         reasoning effort, with --codex only (low, medium, high, …); defaults: proj model <name> --codex
#?   proj reply <task> [--account <alias>] [--size small|large] [--over-limit] [--queue] [--model <model>] [--effort <level>] <prompt...|->   continue the task's session (from now on with that account; model and effort: Codex tasks only)
#?   proj wait <task|queue id> [secs]                     wait until it ends (default 1800 s), then show its status
#?   proj status [name] [--all]                  running count, running and waiting tasks, the last 10 that ended (--all: every one)
#?   proj status <task> [<task>...]              one task: state, model, context, cost, result; several: one line each
#?   proj logs <task> [--all|-f]                 messages and tool calls: the last 40, all, or live
#?   proj transcript <task>                      write the conversation to transcript.md and print its path

# Task dir: $HUB/tasks/<project>/<id>/ — meta (KEY=value), prompt.txt, prompts.log, log.jsonl,
# stderr.log, pid (pid inside the container), exit (written when claude ends), transcript.md (built on the host by
# proj transcript). LOG_DAYS after the end log.jsonl becomes log.jsonl.gz (archive_task): read it with task_log.

task_dir() { # task_dir <id> -> path, searching all projects
  local d
  for d in "$HUB"/tasks/*/"$1"; do [ -d "$d" ] && { echo "$d"; return; }; done
  die "unknown task: $1"
}

meta() { sed -n "s/^$2=//p" "$1/meta" | tail -1; }

archived() { [ -f "$1/log.jsonl.gz" ] && [ ! -f "$1/log.jsonl" ]; }

task_log() { # task_log <task dir>: its log.jsonl, also when archived; fails when there is none
  if archived "$1"; then gzip -dc "$1/log.jsonl.gz" 2>/dev/null; else [ -s "$1/log.jsonl" ] && cat "$1/log.jsonl"; fi
}

task_left() { # task_left <task dir>: what the report's "Left:" line says after a context notice (image/hooks/context-stop)
  task_result "$1" | sed -nE 's/^[^A-Za-z]*Left:[*]*[[:space:]]*//p' | tail -1
}

task_paused() { # told to stop at its context limit in the last run, and work is left (or the report does not say)
  [ -s "$1/context" ] || return 1
  case "$(task_left "$1")" in [Nn]othing*) return 1 ;; esac
}

task_state() { # done | paused | failed | running | lost
  local d="$1" project noted
  if [ -f "$d/exit" ]; then
    if archived "$d"; then noted="$(meta "$d" STATE)"; [ -z "$noted" ] || { echo "$noted"; return; }; fi   # by archive_task
    [ "$(cat "$d/exit")" = 0 ] && [ "$(result_field "$d" is_error)" != true ] || { echo failed; return; }
    if task_paused "$d"; then echo paused; else echo done; fi
    return
  fi
  project="$(meta "$d" PROJECT)"
  if [ -s "$d/pid" ] && docker exec "$(container "$project")" kill -0 "$(cat "$d/pid")" 2>/dev/null; then
    echo running
  else
    echo lost
  fi
}

running_tasks() { # running_tasks [project] -> task dirs; one docker exec per project, however many tasks have no exit file
  local p d pid pids alive
  for p in "$HUB"/tasks/${1:-*}/; do
    pids=""
    for d in "$p"*/; do
      [ -f "$d/meta" ] && [ ! -f "$d/exit" ] && [ -s "$d/pid" ] || continue
      pids="$pids $(cat "$d/pid" 2>/dev/null)" || continue
    done
    [ -n "$pids" ] || continue
    # shellcheck disable=SC2086  # one argument per pid
    alive="$(docker exec "$(container "$(basename "$p")")" sh -c \
      'for p; do kill -0 "$p" 2>/dev/null && echo "$p"; done; :' sh $pids 2>/dev/null | tr '\n' ' ')" || true
    for d in "$p"*/; do
      [ -f "$d/meta" ] && [ ! -f "$d/exit" ] && [ -s "$d/pid" ] || continue
      pid="$(cat "$d/pid" 2>/dev/null)" || continue
      case " $alive " in *" $pid "*) echo "${d%/}" ;; esac
    done
  done
  return 0
}

result_field() { # last result event's field from log.jsonl
  # grep first: it drops nearly the whole log, which jq is slow to parse; jq then picks the real result events.
  task_log "$1" | env LC_ALL=C grep -F '"result"' 2>/dev/null \
    | jq -rs --arg k "$2" '[.[] | select(.type == "result")] | last | .[$k] // empty' 2>/dev/null || true
}

session_id() { # Claude's session id, or the Codex thread id of a --codex task
  { task_log "$1" || true; } \
    | jq -r 'if .type == "system" and .subtype == "init" then .session_id elif .type == "thread.started" then .thread_id else empty end' 2>/dev/null | tail -1
}

task_model() { # the model Claude reported for the last run (an alias resolved by the container's CLI)
  { task_log "$1" || true; } | jq -r 'select(.type == "system" and .subtype == "init") | .model // empty' 2>/dev/null | tail -1
}

codex_ran() { # codex_ran <task dir>: "<model> <effort>" of a Codex task's last turn, from Codex's own record of the thread (its JSON
  # events do not name them); nothing when there is no record
  local t f; t="$(session_id "$1")"; [ -n "$t" ] || return 0
  f="$(find "$(helper_dir codex "$(meta "$1" HELPER)")/sessions" -name "rollout-*-$t.jsonl" 2>/dev/null | head -1)"; [ -n "$f" ] || return 0
  { env LC_ALL=C grep -F '"turn_context"' "$f" || true; } \
    | jq -r 'select(.type == "turn_context") | .payload | select(.model) | "\(.model) \(.effort // "default")"' 2>/dev/null | tail -1
}

CONTEXT_JQ='[inputs | select(contains("\"usage\"")) | fromjson? | objects
    | select(.type == "assistant" and .parent_tool_use_id == null) | .message.usage | objects
    | (.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0) | select(. > 0)]
  | last // empty | "\(. / 1000 | round)k"'
task_context() { # tokens in the main agent's context at its last answer, as "184k"; "-" when unknown (Codex, nothing logged yet)
  local log="$1/log.jsonl" n size c=""
  if archived "$1"; then c="$(meta "$1" CONTEXT)"; echo "${c:--}"; return; fi
  # From the end of the log: the last answer is nearly always there, and proj status asks for every task.
  if [ -s "$log" ]; then
    size=$(($(wc -c < "$log")))   # BSD wc pads with blanks
    for n in 262144 8388608 "$size"; do
      c="$(tail -c "$n" "$log" | jq -Rnr "$CONTEXT_JQ" 2>/dev/null || true)"
      [ -z "$c" ] && [ "$n" -lt "$size" ] || break
    done
  fi
  echo "${c:--}"
}

task_result() { # the final answer: Claude's result event, or the last Codex message (result.md)
  if [ "$(meta "$1" AGENT)" = codex ]; then [ ! -f "$1/result.md" ] || cat "$1/result.md"; return; fi
  # A Stop hook (work log, issue, Rust check) makes the agent go on, and its last words are then about that only:
  # show what it had reported at each of those stops of the last run, too.
  task_log "$1" | env LC_ALL=C grep -E '"subtype":"init"|"type":"text"' 2>/dev/null | jq -nr '
    reduce (inputs | select(.parent_tool_use_id == null)) as $e ({};
      ([$e.message.content[]? | select(.type == "text") | .text] | join("\n\n")) as $t
      | if $e.subtype == "init" then {}
        elif $e.type == "assistant" and $t != "" then (if .id == $e.message.id then .last += "\n\n" + $t else .last = $t end) | .id = $e.message.id
        elif $e.type == "user" and ($t | startswith("Stop hook feedback:")) and .last then .kept += [.last] | .last = null
        else . end)
    | .kept[]? + "\n\n--- after a stop hook:\n"' 2>/dev/null || true
  result_field "$1" result
}

task_account() { # the account of a task's next run: a reply stays where the task was (a Codex thread exists only there)
  local a; [ "$(meta "$1" AGENT)" != codex ] || { meta "$1" HELPER; return; }
  a="$(meta "$1" TASK_ACCOUNT)"; echo "${a:-$(meta "$1" ACCOUNT)}"
}

run_account() { # run_account <task dir>: the account of its last run, "codex:<name>" for a Codex task, "-" when unknown.
  # Reads the file in the shell: proj status calls it for every task.
  local k v acc="" helper="" agent=""
  while IFS='=' read -r k v; do
    case "$k" in ACCOUNT) acc="$v" ;; HELPER) helper="$v" ;; AGENT) agent="$v" ;; esac
  done < "$1/meta"
  if [ "$agent" = codex ]; then echo "codex:${helper:--}"; else echo "${acc:--}"; fi
}

can_launch() { # can_launch <project> [claude|codex] [account] [size]: sets PLACE_ACCOUNT; checks that must pass before a task leaves any trace (branch, worktree, record)
  # Then its place on the account is taken (lib/slots.sh), until the task runs or this proj ends.
  local a="${3:-}"
  github_ready; container_ready "$1"
  if [ "${2:-claude}" = codex ]; then
    a="$(need_helper codex "$a")" || exit 1
    helper_usage_ok codex "$a"
    take_place "codex:$a" small "$1"
  else
    [ -z "$a" ] || [ -s "$(account_dir "$a")/claude.token" ] || die "account '$a' has no Claude token (proj account ls)"
    usage_history 20 </dev/null || true
    take_place "$a" "${4:-small}" "$1"
  fi
}

# Runs in the container: log.jsonl gets secret values as [REDACTED] (image/hooks/secrets). The hook
# does not see failed commands of subagents or Monitor events, and Codex has no such hook, so the log is filtered too. `exit` is
# written after the filter is done. An image from before the filter logs as it did.
LOG_FILTER_SH='log_filter() { f=/usr/local/lib/agent-hub/hooks/secrets; if [ -x "$f" ]; then "$f" stream; else cat; fi; }'

# The issues a task was given: #N, owner/repo#N or an issue URL in any of its prompts, at most five, space-separated.
# Not numbers introduced as pull requests ("PR #1, #2"): #1 may be another repo's, and an issue in the agent's own. In a
# merge task a bare #N is a pull request unless "issue" stands before it.
# pr-check (image/hooks) acts only on tasks that have some; it drops numbers that turn out to be pull requests.
task_issues() { # task_issues <task dir>
  local ref='([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+' sep='([ ,/&]|·|와|과|및|and|then|→|->)+' bare='s/^$//'
  [ -z "$(meta "$1" MERGE)" ] || bare="s/([Ii]ssues?|이슈)[ :]*#/\\1 @/g; s/(^|[^A-Za-z0-9_.-])#[0-9]+/\\1/g; s/ @([0-9])/ #\\1/g"
  sed -E 's|https?://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/issues/([0-9]+)|\1#\2|g' "$1/prompts.log" 2>/dev/null \
    | sed -E "s~(^|[^A-Za-z])([Pp][Rr][Ss]?|[Pp]ull [Rr]equests?)[ :(]*$ref($sep$ref)*~\\1~g; $bare" \
    | grep -oE '(^|[^A-Za-z0-9_/.&#-])([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+' \
    | sed -E 's/^[^A-Za-z0-9#]//' | awk '!seen[$0]++' | head -5 | tr '\n' ' ' | sed 's/ $//' || true
}

start_sha() { # start_sha <task dir>: the commit its branch started from, for the Stop hooks; empty without a branch
  local s b w; s="$(meta "$1" SHA)"; b="$(meta "$1" BRANCH)"; w="$(meta "$1" WORKDIR)"
  # A task from before SHA was recorded: where its branch left the base branch.
  [ -n "$s" ] || [ -z "$b" ] || s="$(git -C "$w" merge-base "$(meta "$1" BASE)" "$b" 2>/dev/null || true)"
  echo "$s"
}

run_env() { # run_env <Claude account>: sets RUN_ENV, the docker exec options that give a run its accounts: this Claude account,
  # and for ask-codex the Codex account used least as far as known. The token goes through the environment, never the command line.
  local h; h="$(pick_helper codex)"
  CLAUDE_CODE_OAUTH_TOKEN="$(cat "$(account_dir "$1")/claude.token")"; export CLAUDE_CODE_OAUTH_TOKEN
  RUN_ENV=(-e CLAUDE_CODE_OAUTH_TOKEN); [ -z "$h" ] || RUN_ENV+=(-e "CODEX_HOME=$CTR_CODEX/$h")
}

launch() { # launch <task dir> [session id to resume]
  local d="$1" resume="${2:-}" id project workdir sys model merge acct prev
  id="$(basename "$d")"; project="$(meta "$d" PROJECT)"; workdir="$(meta "$d" WORKDIR)"
  if [ "$(meta "$d" AGENT)" = codex ]; then launch_codex "$d" "$resume"; return; fi
  acct="$(task_account "$d")"
  can_launch "$project" claude "$acct" "$(task_size "$d")"
  refresh_harness "$project" "$d"; refresh_refs "$project"
  model="$(meta "$d" MODEL)"; [ -n "$model" ] || model="$(project_var "$project" MODEL || true)"
  sys="You run inside an agent-hub project container. Task $id, working directory $workdir"
  if [ -n "$(meta "$d" BRANCH)" ]; then
    sys="$sys on branch $(meta "$d" BRANCH) (from $(meta "$d" BASE)). Commit your changes on this branch with clear messages; do not switch branches."
    sys="$sys$(earlier_note "$d")"
    [ -z "$(git -C "$workdir" ls-files --others --exclude-standard 2>/dev/null | grep -m1 . || true)" ] || [ -n "$resume" ] \
      || sys="$sys Untracked files that are here at the start are not yours: do not commit, change or delete them unless the task says so."
    sys="$sys If you split work across parallel subagents that edit files, give each one its own worktree (Agent tool isolation: \"worktree\") and merge their results into this branch."
  else
    sys="$sys on the checked-out branch. Do not commit unless the task asks."
  fi
  if ! is_repo "$workdir"; then
    sys="$sys This is a multi-repo workspace: each subfolder with its own .git is a separate repository. Commit in the repository you changed, on a new branch, never on its default branch."
  fi
  merge="$(meta "$d" MERGE)"
  if [ -n "$merge" ]; then
    sys="$sys This is a merge task: the user asked to merge. You may switch to the pull requests' branches. Merge them one at a time in the order the task gives: bring each up to date with its base branch, resolve conflicts, run the project's checks, push, then merge with gh pr merge (a repo without a remote, or branches without a pull request: git merge into the default branch locally). Stop and report if a conflict needs a product decision."
  else
    sys="$sys Do not merge pull requests, git merge into the default branch, or push to it: merging happens only in merge tasks the user asks for."
  fi
  sys="$sys Run subagents in the foreground and wait for them: never end your turn while a background subagent runs (ending the task stops it and leaves its worktree uncommitted). Before you finish, remove what this task created outside the commit: scratch containers, temp files, caches it made in odd places. Keep what later tasks reuse: target/, node_modules and .pnpm-store at the project root (never commit them). Name temp files with the task id or use mktemp, never a fixed /tmp name (parallel tasks share /tmp)."
  sys="$sys Builds and tests of all projects on this machine take turns: cargo and pnpm wait by themselves, put \`heavy\` in front of other heavy commands (docker build, cargo or tests inside another container). A script that runs several of them (scripts/verify.sh): run it as it is when it calls \`heavy\` itself (\`grep heavy scripts/verify.sh\` finds it), because then it waits once and not at all for code that already passed; otherwise \`heavy\` once in front of the script, so that it waits once. A short run of a tool that is already built: \`heavy --light\`, or nothing. Give such commands a long timeout (up to 3600000 ms); a wait is normal, never stop or repeat a waiting command."
  sys="$sys Command output over 10,000 characters is cut to a short preview, with the rest in a file. Ask for the part you need (rg with a limit, sed -n ranges of about 150 lines) and do not run many large reads side by side: all of it stays in your context."
  sys="$sys Helper on your PATH, for work you can hand off (see --help): ask-codex (read-only analysis; --write for one scoped change; --image <file> for a GPT image). --write runs do not commit: review its diff and commit yourself. Give them a narrow scope and ask for a short structured answer; never use them to review whole diffs."
  sys="$sys$(relay_note "$project")"
  sys="$sys Do not push or open pull requests unless the task asks. End with a short report: what changed, how you verified it, open questions. In the report, give file paths relative to the working directory, never absolute."
  rm -f "$d/exit" "$d/pid" "$d/context" "$d/pushed"
  prev="$(meta "$d" ACCOUNT)"
  [ -z "$prev" ] || [ "$prev" = "$acct" ] || usage_switch "$d" "$prev" "$acct"
  echo "ACCOUNT=$acct" >> "$d/meta"   # usage is tracked per account
  ensure_up "$project"; ensure_settings "$project"   # profile rules from the repo, for this run
  image_stale "$project"
  run_env "$acct"
  # Detached inside the container so the run outlives this shell; the sh pid marks it running.
  docker exec -d "${RUN_ENV[@]}" ${merge:+-e AGENT_HUB_ALLOW_MERGE=1} -e AGENT_HUB_TASK_ISSUES="$(task_issues "$d")" -e AGENT_HUB_TASK_START="$(date +%s)" -e AGENT_HUB_TASK_SHA="$(start_sha "$d")" -e AGENT_HUB_TASK_BRANCH="$(meta "$d" BRANCH)" -e AGENT_HUB_TASK_ID="$id" -e RELAY_SPACE="$(relay_space "$project")" -e HEAVY_SLOTS="$HEAVY_SLOTS" -e AGENT_HUB_CONTEXT_MAX="$TASK_CONTEXT_MAX" "$(container "$project")" sh -c '
    t="$1"; w="$2"; s="$3"; shift 3
    echo $$ > "$t/pid"
    cd "$w" || { echo 127 > "$t/exit"; exit 0; }
    '"$LOG_FILTER_SH"'
    { agent-run -p --output-format stream-json --verbose --permission-mode bypassPermissions \
      --append-system-prompt "$s" "$@" < "$t/prompt.txt" 2>> "$t/stderr.log"; echo $? > "$t/rc"; } | log_filter >> "$t/log.jsonl"
    f=/usr/local/lib/agent-hub/hooks/pause-push; [ ! -s "$t/context" ] || [ ! -x "$f" ] || "$f" "$t" "$w"
    mv "$t/rc" "$t/exit" || echo 1 > "$t/exit"' sh "$CTR_TASKS/$id" "$workdir" "$sys" ${model:+--model "$model"} ${resume:+--resume "$resume"}
  unset CLAUDE_CODE_OAUTH_TOKEN
  place_started "$id"
  echo "$id started ($project, account $acct). proj status $id · proj logs $id -f"
}

launch_codex() { # launch_codex <task dir> [thread id to resume]: the task runs Codex (ask-codex --task) instead of Claude
  local d="$1" resume="${2:-}" id project workdir sys helper model effort
  id="$(basename "$d")"; project="$(meta "$d" PROJECT)"; workdir="$(meta "$d" WORKDIR)"
  helper="$(task_account "$d")"
  model="$(meta "$d" MODEL)"; model="${model:-$(project_var "$project" CODEX_MODEL)}"
  effort="$(meta "$d" EFFORT)"; effort="${effort:-$(project_var "$project" CODEX_EFFORT)}"
  can_launch "$project" codex "$helper"
  refresh_refs "$project"
  # Codex exec has no system prompt option: the rules go in front of the first prompt (a resumed thread has them).
  if [ -z "$resume" ]; then
    sys="You are the task agent of an agent-hub project container (not a helper). Task $id, working directory $workdir"
    if [ -n "$(meta "$d" BRANCH)" ]; then
      sys="$sys on branch $(meta "$d" BRANCH) (from $(meta "$d" BASE)). Commit your changes on this branch with clear messages; do not switch branches."
      sys="$sys$(earlier_note "$d")"
    else
      sys="$sys on the checked-out branch. Do not commit unless the task asks."
    fi
    is_repo "$workdir" || sys="$sys This is a multi-repo workspace: each subfolder with its own .git is a separate repository. Commit in the repository you changed, on a new branch, never on its default branch."
    sys="$sys Do not merge, push, open pull requests, or read .env files. Run the project's checks for what you changed. Builds and tests of all projects take turns: cargo and pnpm may wait a long time (put \`heavy\` once in front of a script that runs several of them, such as scripts/verify.sh, but not when the script calls \`heavy\` itself: \`grep heavy scripts/verify.sh\` finds it; and \`heavy --light\` in front of a short run of a tool that is already built), so give them a long timeout and never stop or repeat a waiting command. Remove what this task created outside the commit (temp files; keep target/, node_modules and .pnpm-store). End with a short report: what changed, how you verified it, open questions; file paths relative to the working directory."
    sys="$sys$(relay_note "$project")"
    if [ -s "$(relay_token_file "$project")" ]; then
      sys="$sys Relay is also your MCP server relay (if its tools are not listed, find them with tool search). Manuals: list_manuals, get_manual."
      [ ! -s "$(helper_relay_file "$helper")" ] || sys="$sys When the task names a work item in Relay, or a manual there asks for it, record your work with start_work and add_result; never put secrets into it."
    fi
    printf '%s\n\nTask:\n%s\n' "$sys" "$(cat "$d/prompt.txt")" > "$d/codex-prompt.txt"
  else
    cp "$d/prompt.txt" "$d/codex-prompt.txt"
  fi
  rm -f "$d/exit" "$d/pid" "$d/result.md"
  ensure_up "$project"
  image_stale "$project"
  # The guard judges writes against the whole project folder, as for Claude tasks.
  docker exec -d -e CODEX_HOME="$CTR_CODEX/$helper" -e AGENT_HUB_TASK_ID="$id" -e RELAY_SPACE="$(relay_space "$project")" -e AGENT_HUB_PROJECT_DIR="$(project_var "$project" PROJECT_DIR)" -e HEAVY_SLOTS="$HEAVY_SLOTS" "$(container "$project")" sh -c '
    t="$1"; w="$2"; shift 2
    echo $$ > "$t/pid"
    cd "$w" || { echo 127 > "$t/exit"; exit 0; }
    '"$LOG_FILTER_SH"'
    { ask-codex --task --last "$t/result.md" "$@" - < "$t/codex-prompt.txt" 2>> "$t/stderr.log"; echo $? > "$t/rc"; } | log_filter >> "$t/log.jsonl"
    mv "$t/rc" "$t/exit" || echo 1 > "$t/exit"' sh "$CTR_TASKS/$id" "$workdir" ${model:+--model "$model"} ${effort:+--effort "$effort"} ${resume:+--resume "$resume"}
  place_started "$id"
  echo "$id started ($project, codex account $helper). proj status $id · proj logs $id -f"
}

new_task_id() { # new_task_id <project> -> yymmdd-HHMMSS-NNNN (random NNNN), unique in all projects (task_dir looks ids up globally).
  # The id is reserved by creating its task dir (mkdir is atomic), so tasks started in the same second never share one.
  local id
  mkdir -p "$HUB/tasks/$1"
  while :; do
    id="$(date +%y%m%d-%H%M%S)-$(printf '%04d' $((RANDOM % 10000)))"
    ls -d "$HUB"/tasks/*/"$id" >/dev/null 2>&1 && continue
    mkdir "$HUB/tasks/$1/$id" 2>/dev/null && { echo "$id"; return; }
  done
}

base_start() { # base_start <repo> <branch>: origin/<branch> when the local branch is behind it, else <branch>
  local b="$2"
  if git -C "$1" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null \
    && git -C "$1" merge-base --is-ancestor "refs/heads/$b" "refs/remotes/origin/$b"; then
    echo "origin/$b"
  else
    git -C "$1" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null \
      && ! git -C "$1" merge-base --is-ancestor "refs/remotes/origin/$b" "refs/heads/$b" \
      && echo "proj: warning: $b and origin/$b have diverged in $(tilde "$1"); branching from local $b" >&2
    echo "$b"
  fi
}

earlier_note() { # earlier_note <task dir>: for a --from task
  local f; f="$(meta "$1" FROM)"; [ -n "$f" ] || return 0
  [ "$f" != "$(meta "$1" BRANCH)" ] || f="This branch"   # it goes on in the earlier task's worktree
  printf ' %s holds earlier work on this topic from another session. If its plan (docs/plans/) has a "Read next" list, read the plan, those lines and the git log, and open more only when a step needs it. Otherwise read its git log and its diff against the default branch before you continue.' "$f"
}
folder_users() { # folder_users <folder> [not this task dir]: tasks that run in this very folder, or were started there within the last minute
  local t
  { running_tasks; grep -lxF "WORKDIR=$1" "$HUB"/tasks/*/*/meta 2>/dev/null | while IFS= read -r t; do
      [ -f "${t%/meta}/exit" ] || [ -z "$(find "$t" -mmin -1 2>/dev/null)" ] || echo "${t%/meta}"
    done; } | sort -u | while IFS= read -r t; do
    [ "$t" = "${2:-}" ] || [ "$(meta "$t" WORKDIR)" != "$1" ] || basename "$t"
  done
}
reuse_worktree() { # reuse_worktree <repo> <earlier task's dir>: prints its worktree when a --from task can go on in it, so that
  # build output there (target/) is used again. Otherwise says why not on stderr.
  local w b why=""; w="$(meta "$2" WORKDIR)"
  case "$w" in "$1"/.worktrees/*) [ -d "$w" ] || return 0 ;; *) return 0 ;; esac
  b="$(git -C "$w" symbolic-ref -q --short HEAD || true)"
  if [ -z "$b" ] || [ "$b" = "$(default_branch "$1")" ]; then why="it is not on a branch of its own"
  elif [ -n "$(folder_users "$w")" ]; then why="task $(folder_users "$w" | head -1) works in it"
  elif [ -n "$(git -C "$w" status --porcelain --untracked-files=no)" ]; then why="it has uncommitted changes"
  elif git -C "$1" worktree list --porcelain | awk -v w="$w" '/^worktree / { on = substr($0, 10) == w } on && /^locked/ { f = 1 } END { exit !f }'; then why="it is locked"
  else echo "$w"; return; fi
  echo "proj: new worktree, $(tilde "$w") is not reused: $why" >&2
}

switch_blocked() { # switch_blocked <checkout> [commit to switch to]: why not; untracked files only block when that commit has them
  local top f n
  if ! top="$(git -C "$1" rev-parse --show-toplevel)" || ! n="$(git -C "$1" status --porcelain --untracked-files=no)" || [ -n "$n" ]; then
    echo "uncommitted changes ($(git -C "$1" rev-parse --abbrev-ref HEAD))"; return; fi
  [ -n "${2:-}" ] || return 0
  # Ignored files too: git switch would overwrite those without a word.
  n="$(git -C "$top" -c core.quotePath=false diff --no-renames --diff-filter=A --name-only HEAD "$2" -- | while IFS= read -r f; do
    if [ -e "$top/$f" ] || [ -L "$top/$f" ]; then printf '%s ' "$f"; fi
  done)"
  [ -z "$n" ] || echo "files outside git that $2 would overwrite: ${n% }"
}
task_workdir() { # task_workdir <dir> <id> <worktree 0|1> [base branch]: checks, then sets WORKDIR BRANCH BASE (git changes only after all checks)
  local dir="$1" id="$2" wt="$3" t tw start why
  WORKDIR="$dir"; BRANCH=""; BASE=""
  if [ "$wt" = 0 ]; then
    # One agent per checkout: refuse when a running task works in this folder, inside it, or above it.
    for t in $(running_tasks); do
      tw="$(meta "$t" WORKDIR)"
      case "$tw" in */.worktrees/*) continue ;; esac   # --worktree tasks have their own folder
      case "$dir/" in "$tw/"*) busy "task $(basename "$t") is already working in $(tilde "$tw"); wait for it, or use --worktree for parallel work" ;; esac
      case "$tw/" in "$dir/"*) busy "task $(basename "$t") is already working in $(tilde "$tw"); wait for it, or use --worktree for parallel work" ;; esac
    done
  fi
  is_repo "$dir" && git -C "$dir" rev-parse -q --verify HEAD >/dev/null 2>&1 || {
    [ "$wt" = 0 ] || die "--worktree needs a git repository with a commit"
    [ -z "${4:-}" ] || die "--from needs a git repository; pick one with --repo <folder>"
    return 0   # workspace root or empty repo: in place, no branch
  }
  BRANCH="agent/$id"
  [ -z "${4:-}" ] || git -C "$dir" rev-parse -q --verify "refs/heads/$4" >/dev/null || die "no branch $4 in $(tilde "$dir") (wrong --repo?)"
  for t in /.worktrees/ /.claude/worktrees/ /.pnpm-store/; do   # worktrees and pnpm's store stay out of git status
    grep -qxF "$t" "$dir/.git/info/exclude" 2>/dev/null || echo "$t" >> "$dir/.git/info/exclude"
  done
  why=""; [ "$wt" = 1 ] || why="$(switch_blocked "$dir")"
  [ -z "$why" ] || die "$(tilde "$dir") has $why; commit or discard them first, or use --worktree"
  # New work starts from the remote's current default branch; --from continues a local branch as it is.
  if [ -n "${4:-}" ]; then
    BASE="$4"; start="$4"
  else
    sync_origin "$dir"; BASE="$(default_branch "$dir")"
    git -C "$dir" rev-parse -q --verify "refs/heads/$BASE" >/dev/null || die "no default branch in $(tilde "$dir") (HEAD is detached)"
    start="$(base_start "$dir" "$BASE")"
  fi
  [ "$wt" = 1 ] || why="$(switch_blocked "$dir" "$start")"
  [ -z "$why" ] || die "$(tilde "$dir") has $why; move them away first, or use --worktree"
  if [ "$wt" = 1 ]; then
    WORKDIR="$dir/.worktrees/$id"
    git -C "$dir" worktree add -q --no-track -b "$BRANCH" "$WORKDIR" "$start"
  else
    git -C "$dir" switch -q --no-track -c "$BRANCH" "$start"
  fi
  # Fast-forward the local default branch too (diff and close use it); skipped while another worktree has it checked out.
  [ "$start" = "$BASE" ] || git -C "$dir" fetch -q . "refs/remotes/origin/$BASE:refs/heads/$BASE" >/dev/null 2>&1 || true
}

cmd_task() {
  local name="${1:-}" wt=0 sub="" from="" merge="" model="" effort="" account="" size="" queue="" agent=claude id dir d t earlier="" reuse="" prompt WORKDIR BRANCH BASE
  require_project "$name"; shift
  while :; do
    case "${1:-}" in
      --codex) agent=codex; shift ;;   # Codex does the task, not Claude
      --worktree) wt=1; shift ;;
      --repo) sub="${2:-}"; shift 2 ;;
      --from) from="${2:-}"; shift 2 ;;   # task id or branch: new session on a new branch cut from it
      --model)   # this task and its replies only; the project's model (proj model) stays as it is
        case "${2:-}" in ''|-*|*[[:space:]]*) die "--model takes a model alias or name (opus, sonnet, haiku, claude-…; with --codex gpt-…)" ;; esac
        model="$2"; shift 2 ;;
      --effort) valid_effort "${2:-}"; effort="$2"; shift 2 ;;
      --account)   # this task and its replies only, so tasks of one project can run on different accounts
        valid_name "${2:-}" || die "--account takes an account (proj usage)"
        account="$2"; shift 2 ;;
      --size) valid_size "${2:-}"; size="$2"; shift 2 ;;
      --over-limit) OVER_LIMIT=1; shift ;;
      --queue) queue=1; shift ;;
      --merge) merge=1; shift ;;   # the user asked to merge: lifts the guard hook's merge gate for this task
      --*) die "unknown option: $1" ;;   # not silently part of the prompt
      *) break ;;
    esac
  done
  if [ "${1:-}" = - ]; then prompt="$(cat)"; else prompt="$*"; fi
  [ -n "$prompt" ] || die "usage: proj task <name> [--repo <folder>] [--worktree] [--from <task|branch>] [--model <model>] [--account <alias>] [--size small|large] [--over-limit] [--queue] [--merge | --codex [--effort <level>]] <prompt...|->"
  [ "$agent" = claude ] || [ -z "$merge" ] || die "--merge tasks run Claude only"
  if [ "$agent" = claude ]; then [ -z "$effort" ] || die "--effort goes with --codex only"
  elif [ -n "$model" ]; then
    case "$model" in opus*|sonnet*|haiku*|fable*|claude*) die "with --codex, --model takes a Codex model (gpt-…), not $model" ;; esac
    valid_codex_model "$model"
  fi
  [ "$agent" = claude ] || [ -z "$size$queue$OVER_LIMIT" ] || die "--size, --over-limit and --queue are for Claude accounts; they do not go with --codex"
  if [ -n "$queue" ]; then
    set -- "$name"
    [ -z "$sub" ] || set -- "$@" --repo "$sub"
    [ "$wt" = 0 ] || set -- "$@" --worktree
    [ -z "$from" ] || set -- "$@" --from "$from"
    [ -z "$model" ] || set -- "$@" --model "$model"
    [ -z "$size" ] || set -- "$@" --size "$size"
    [ -z "$OVER_LIMIT" ] || set -- "$@" --over-limit
    [ -z "$merge" ] || set -- "$@" --merge
    [ -z "$account" ] || set -- "$@" --account "$account"
    queue_add "${account:-any}" "$prompt" task "$@"; return
  fi
  [ -n "$size" ] || size="$(model_size "${model:-$(project_var "$name" MODEL || true)}")"
  if [ -n "$from" ] && [ -d "$(task_dir "$from" 2>/dev/null || true)" ]; then
    earlier="$(task_dir "$from")"; from="$(meta "$earlier" BRANCH)"
    [ -n "$from" ] || die "task has no branch to continue from"
  fi
  dir="$(project_var "$name" PROJECT_DIR)"
  [ -d "$dir" ] || die "$name's folder $(tilde "$dir") is gone (proj rm $name, or restore the folder)"
  if [ -n "$sub" ]; then
    [ -d "$dir/$sub" ] || die "no folder $sub in $name ($(tilde "$dir/$sub") is gone); repos: $(ws_repos "$dir")"
    is_repo "$dir/$sub" || die "$sub is not a git repository in $name (proj add $name $sub …); repos: $(ws_repos "$dir")"
    dir="$dir/$sub"
  fi
  if [ "$wt" = 0 ]; then
    t="$(queue_folder "$name" "$sub")"; [ -z "$t" ] || queue_first "$t" "the checkout $(tilde "$dir")"
  fi
  can_launch "$name" "$agent" "$account" "$size"; account="$PLACE_ACCOUNT"
  id="$(new_task_id "$name")"
  d="$HUB/tasks/$name/$id"
  trap "rmdir $(printf %q "$d") 2>/dev/null || true" EXIT   # a failed check drops the empty reservation
  [ "$wt" = 0 ] || [ -z "$earlier" ] || reuse="$(reuse_worktree "$dir" "$earlier")"
  if [ -n "$reuse" ]; then
    WORKDIR="$reuse"; BRANCH="$(git -C "$reuse" symbolic-ref --short HEAD)"; BASE="$(git -C "$reuse" rev-parse HEAD)"; from="$BRANCH"
  else task_workdir "$dir" "$id" "$wt" "$from"; fi
  printf '%s\n' "$prompt" > "$d/prompt.txt"
  printf '## %s\n%s\n\n' "$(date '+%F %T')" "$prompt" > "$d/prompts.log"
  printf 'PROJECT=%s\nWORKDIR=%s\nBRANCH=%s\nBASE=%s\nSHA=%s\nCREATED=%s\n' "$name" "$WORKDIR" "$BRANCH" "$BASE" \
    "$([ -z "$BRANCH" ] || git -C "$WORKDIR" rev-parse HEAD)" "$(date '+%F %T')" > "$d/meta"
  [ -z "$from" ] || echo "FROM=$from" >> "$d/meta"
  [ -z "$merge" ] || echo "MERGE=1" >> "$d/meta"
  [ -z "$model" ] || echo "MODEL=$model" >> "$d/meta"
  [ -z "$effort" ] || echo "EFFORT=$effort" >> "$d/meta"
  if [ "$agent" = claude ]; then printf 'TASK_ACCOUNT=%s\nSIZE=%s\n' "$account" "$size"; else printf 'AGENT=%s\nHELPER=%s\n' "$agent" "${account#codex:}"; fi >> "$d/meta"
  trap - EXIT
  launch "$d"
}

cmd_reply() {
  local id="${1:-}" d sid prompt w b t account="" size="" queue="" model="" effort=""
  [ -n "$id" ] || die "usage: proj reply <task> [--account <alias>] [--size small|large] [--over-limit] [--queue] [--model <model>] [--effort <level>] <prompt...|->"
  d="$(task_dir "$id")"; shift
  while :; do
    case "${1:-}" in
      --account) valid_name "${2:-}" || die "--account takes a Claude account (proj account ls)"; account="$2"; shift 2 ;;
      --size) valid_size "${2:-}"; size="$2"; shift 2 ;;
      --over-limit) OVER_LIMIT=1; shift ;;
      --queue) queue=1; shift ;;
      --model) valid_codex_model "${2:-}"; model="$2"; shift 2 ;;
      --effort) valid_effort "${2:-}"; effort="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  [ -z "$account$size$queue$OVER_LIMIT" ] || [ "$(meta "$d" AGENT)" != codex ] || die "$id is a Codex task: it stays on its account, and --size, --over-limit and --queue are for Claude"
  [ -z "$model$effort" ] || [ "$(meta "$d" AGENT)" = codex ] || die "$id is a Claude task: --model and --effort on reply are for Codex tasks. Another model: proj task $(meta "$d" PROJECT) --from $id --model <model> <prompt>"
  [ -n "$queue" ] || [ "$(task_state "$d")" != running ] || busy "$id is still running"
  if [ "${1:-}" = - ]; then prompt="$(cat)"; else prompt="$*"; fi
  [ -n "$prompt" ] || die "empty prompt"
  if [ -n "$queue" ]; then
    set -- "$id"; [ -z "$size" ] || set -- "$@" --size "$size"; [ -z "$OVER_LIMIT" ] || set -- "$@" --over-limit
    account="${account:-$(task_account "$d")}"
    queue_add "$account" "$prompt" reply "$@" --account "$account"; return
  fi
  sid="$(session_id "$d")"
  [ -n "$sid" ] || die "$id has no session to resume (see $d/stderr.log)"
  w="$(meta "$d" WORKDIR)"; b="$(meta "$d" BRANCH)"
  # A removed worktree (proj clean, close) comes back from its branch.
  case "$w" in */.worktrees/*)
    [ -d "$w" ] || [ -z "$b" ] || git -C "$(dirname "$(dirname "$w")")" worktree add -q "$w" "$b" >/dev/null 2>&1 || true ;;
  esac
  # Resume needs the session file and the folder it ran in; otherwise start fresh from the task's branch.
  [ -d "$w" ] && { [ "$(meta "$d" AGENT)" = codex ] || [ -n "$(find "$HUB/sessions/$(meta "$d" PROJECT)" -name "$sid.jsonl" 2>/dev/null | head -1)" ]; } \
    || die "cannot resume $id: its session or folder is gone. Start a new session from its branch: proj task $(meta "$d" PROJECT) --from $id <prompt>"
  if [ -n "$b" ]; then t="$(folder_users "$w" "$d" | head -1)"; [ -z "$t" ] || busy "task $t is working in $(tilde "$w"); wait for it"; fi
  if [ -n "$b" ] && [ -d "$w" ] && [ "$(git -C "$w" rev-parse --abbrev-ref HEAD)" != "$b" ]; then
    # Checkout task whose checkout moved on (proj close or a later task): resume on its own branch.
    t="$(switch_blocked "$w" "$b")"; [ -z "$t" ] || die "$(tilde "$w") has $t; commit, move or discard them first"
    git -C "$w" switch -q "$b"
  fi
  # Before anything changes: a refused reply leaves the task as it was.
  can_launch "$(meta "$d" PROJECT)" "$(meta "$d" AGENT)" "${account:-$(task_account "$d")}" "${size:-$(task_size "$d")}"
  [ -z "$account" ] || echo "TASK_ACCOUNT=$account" >> "$d/meta"
  [ -z "$size" ] || echo "SIZE=$size" >> "$d/meta"
  [ -z "$model" ] || echo "MODEL=$model" >> "$d/meta"
  [ -z "$effort" ] || echo "EFFORT=$effort" >> "$d/meta"
  ! archived "$d" || gzip -d "$d/log.jsonl.gz" </dev/null || die "cannot unpack $(tilde "$d/log.jsonl.gz")"   # the run appends to it (a Codex task)
  printf '%s\n' "$prompt" > "$d/prompt.txt"
  printf '## %s\n%s\n\n' "$(date '+%F %T')" "$prompt" >> "$d/prompts.log"
  launch "$d" "$sid"
}

cmd_status() {
  local d state ran
  [ $# -gt 1 ] || case "${1:-}" in q[0-9]*) if [ -d "$HUB/queue/$1" ]; then printf 'queued   %s\nstate    %s\n' "$1" "$(queue_state "$1")"; cat "$HUB/queue/$1/out"; return; fi ;; esac
  case " $* " in *" --all "*) [ $# -le 2 ] || die "usage: proj status [name] [--all] | <task> [<task>...]"
    [ "${1:-}" != --all ] || shift
    case "${1:-*}" in --all|'*') status_list '*' all ;; *) [ -f "$(env_file "$1")" ] || die "unknown project: $1 (proj ls)"; status_list "$1" all ;; esac; return ;; esac
  if [ -z "${1:-}" ]; then status_list "*"; return; fi
  if [ $# -gt 1 ]; then status_tasks "$@"; return; fi
  if [ -f "$(env_file "$1")" ]; then status_list "$1"; return; fi
  d="$(task_dir "$1")"; state="$(task_state "$d")"
  printf 'task     %s\nproject  %s\nstate    %s\nbranch   %s\nworkdir  %s\ncreated  %s\n' \
    "$1" "$(meta "$d" PROJECT)" "$state" "$(meta "$d" BRANCH)" \
    "$(tilde "$(meta "$d" WORKDIR)")$([ -d "$(meta "$d" WORKDIR)" ] || echo ' (gone)')" "$(meta "$d" CREATED)"
  [ ! -s "$d/pushed" ] || printf 'pushed   %s\n' "$(cat "$d/pushed")"
  if [ "$state" = paused ]; then
    printf 'paused   at %sk tokens of context. left: %s\n         go on in a fresh session: proj task %s --from %s …\n' "$(tail -1 "$d/context" | awk '{print int($2 / 1000)}')" \
      "$(task_left "$d" | grep . || echo 'the report has no "Left:" line, check it')" "$(meta "$d" PROJECT)" "$1"
  fi
  [ ! -f "$d/transcript.md" ] || [ "$d/exit" -nt "$d/transcript.md" ] || printf 'transcript %s\n' "$(tilde "$d/transcript.md")"
  if [ "$(meta "$d" AGENT)" = codex ]; then
    ran="$(codex_ran "$d")"
    if [ -n "$ran" ]; then printf 'model    %s\neffort   %s\n' "${ran% *}" "${ran##* }"
    else printf 'model    - (Codex has no record of a turn yet)\neffort   -\n'; fi
    printf 'agent    codex (account %s), %s tokens in / %s out\n\n' "$(meta "$d" HELPER)" \
      "$(task_log "$d" | jq -s '[.[] | select(.type == "turn.completed") | .usage.input_tokens // 0] | add // 0' 2>/dev/null)" \
      "$(task_log "$d" | jq -s '[.[] | select(.type == "turn.completed") | .usage.output_tokens // 0] | add // 0' 2>/dev/null)"
  else
    printf 'account  %s\nsize     %s\nmodel    %s\ncontext  %s\n' "$(meta "$d" ACCOUNT)" "$(task_size "$d")" "$(task_model "$d")" "$(task_context "$d")"
    printf 'cost     %s USD, %s turns\n\n' "$(result_field "$d" total_cost_usd)" "$(result_field "$d" num_turns)"
  fi
  task_result "$d"
  if [ -s "$d/stderr.log" ]; then echo; echo "--- stderr (tail)"; tail -5 "$d/stderr.log"; fi
}

STATUS_RECENT=10   # ended tasks in proj status without --all
STATUS_ROW='%-19s %-20s %-8s %-10s %-7s %-5s %-12s %-7s %s\n'

status_head() { # shellcheck disable=SC2059
  printf "$STATUS_ROW" TASK PROJECT STATE ACCOUNT CONTEXT SIZE MODEL COST PROMPT; }

status_row() { # status_row <task dir> <running_tasks output>: one line of proj status
  local d="$1" state prompt="" size=- facts="- -"
  if [ -f "$d/exit" ]; then state="$(task_state "$d")"
  else case $'\n'"$2"$'\n' in *$'\n'"$d"$'\n'*) state=running ;; *) state=lost ;; esac; fi
  IFS= read -r prompt 2>/dev/null < "$d/prompt.txt" || true
  if [ "$(meta "$d" AGENT)" != codex ]; then
    size="$(task_size "$d")"
    # The end of the log has both. Archived logs are not unpacked for a list.
    [ ! -s "$d/log.jsonl" ] || facts="$(tail -c 262144 "$d/log.jsonl" | jq -Rnr '
      reduce (inputs | fromjson? | objects) as $e ({m: "-", c: "-"};
        if $e.type == "assistant" and $e.parent_tool_use_id == null and (($e.message.model // "") | startswith("claude-")) then .m = ($e.message.model | ltrimstr("claude-"))
        elif $e.type == "result" and $e.total_cost_usd then .c = "$" + ($e.total_cost_usd * 100 | round / 100 | tostring) else . end)
      | "\(.m) \(.c)"' 2>/dev/null || true)"
    [ -n "$facts" ] || facts="- -"
  fi
  # shellcheck disable=SC2059
  printf "$STATUS_ROW" "${d##*/}" "$(basename "$(dirname "$d")")" "$state" "$(run_account "$d")" "$(task_context "$d")" "$size" \
    "${facts% *}" "${facts##* }" "${prompt:0:60}"
}

status_tasks() { # status_tasks <task|queue id>...: one line each
  local id d running; running="$(running_tasks)"
  status_head
  for id; do
    case "$id" in q[0-9]*) if [ -d "$HUB/queue/$id" ]; then queue_lines | awk -v i="$id" '$1 == i'; continue; fi ;; esac
    d="$(task_dir "$id" 2>/dev/null)" || { echo "$id unknown task"; continue; }
    status_row "$d" "$running"
  done
}

ended_tasks() { # ended_tasks <project|"*"> <running_tasks output>: task dirs, the last ended first. Not inline in $(…): bash 3.2 and case
  local p d
  for p in "$HUB"/tasks/$1/; do
    p="${p%/}"; [ -f "$(env_file "${p##*/}")" ] || continue   # project removed with `proj rm`
    for d in "$p"/*/; do
      d="${d%/}"; [ -f "$d/meta" ] || continue
      if [ -f "$d/exit" ]; then printf '%s\0' "$d/exit"; continue; fi
      case $'\n'"$2"$'\n' in *$'\n'"$d"$'\n'*) ;; *) printf '%s\0' "$d/meta" ;; esac   # lost
    done
  done | xargs -0 stat -f '%m %N' 2>/dev/null | sort -k1,1rn -k2r | sed -e 's/^[0-9]* //' -e 's,/[a-z]*$,,' || true
}

status_list() { # status_list <project|"*"> [all]: running tasks, then ended ones, the last ended first; checks what runs once for all
  local p d running ended n ids
  running="$(running_tasks)"
  printf 'tasks running %s/%s (MAX_TASKS)\n' "$(printf '%s' "$running" | grep -c . || true)" "$MAX_TASKS"
  status_head
  ended="$(ended_tasks "$1" "$running")"
  n="$(printf '%s' "$ended" | grep -c . || true)"
  printf '%s\n' "$running" | while IFS= read -r d; do
    [ -n "$d" ] || continue
    p="$(basename "$(dirname "$d")")"; [ "$1" = '*' ] || [ "$1" = "$p" ] || continue
    [ ! -f "$(env_file "$p")" ] || status_row "$d" "$running"
  done
  printf '%s\n' "$ended" | awk -v n="$([ -n "${2:-}" ] || echo "$STATUS_RECENT")" 'n == "" || NR <= n' | while IFS= read -r d; do
    [ -z "$d" ] || status_row "$d" ""
  done
  if [ "$1" = '*' ]; then queue_lines
  else ids=" $(queue_tasks | awk -v p="$1" '$1 == p { print $2 }' | tr '\n' ' ')"; queue_lines | awk -v ids="$ids" 'index(ids, " " $1 " ")'; fi
  [ -n "${2:-}" ] || [ "$n" -le "$STATUS_RECENT" ] || echo "($((n - STATUS_RECENT)) older: proj status$([ "$1" = '*' ] || echo " $1") --all)"
}

# One line per step of a task log: Claude stream-json, or Codex --json events (--codex tasks).
LOG_JQ='if .type == "assistant" then .message.content[]?
    | if .type == "text" then .text
      elif .type == "tool_use" then "→ \(.name) \(.input | tostring | .[0:160])"
      else empty end
  elif .type == "item.completed" then .item
    | if .type == "agent_message" then .text
      elif .type == "command_execution" then "→ shell \(.command | tostring | .[0:160]) (exit \(.exit_code // "?"))"
      elif .type == "file_change" then "→ edit \([.changes[]?.path] | join(", "))"
      elif .type == "mcp_tool_call" then "→ \(.server // "mcp").\(.tool // "?")"
      elif .type == "web_search" then "→ web search \(.query // "")"
      elif .type == "error" then "error: \(.message)"
      else empty end
  elif .type == "turn.failed" then "turn failed: \(.error.message // "?")"
  elif .type == "error" then "error: \(.message // "?")"
  else empty end'

LOGS_RECENT=40   # messages and calls in proj logs without --all
cmd_logs() {
  local d filter items n
  [ -n "${1:-}" ] || die "usage: proj logs <task> [--all|-f]"
  d="$(task_dir "$1")"
  filter="$LOG_JQ"
  if [ "${2:-}" = -f ] && ! archived "$d"; then
    # Stops when the task ends, so callers (the hub agent) are never left with an endless process.
    ( tail -n +1 -F "$d/log.jsonl" 2>/dev/null | jq --unbuffered -r "$filter" ) 2>/dev/null &
    local p=$!
    wait_task "$d" 86400 || true
    sleep 1; pkill -P "$p" 2>/dev/null || true; kill "$p" 2>/dev/null || true
  else
    if [ "${2:-}" = --all ]; then task_log "$d" | jq -r "$filter" || true
    else
      # One JSON string per line, so that 40 counts messages and calls, not lines of text.
      items="$(task_log "$d" | jq -c "$filter" || true)"; n="$(printf '%s' "$items" | grep -c . || true)"
      [ "$n" -le "$LOGS_RECENT" ] || echo "($((n - LOGS_RECENT)) earlier: proj logs $1 --all)"
      printf '%s\n' "$items" | tail -n "$LOGS_RECENT" | jq -r .
    fi
    [ ! -s "$d/stderr.log" ] || { echo "--- stderr"; cat "$d/stderr.log"; }
  fi
}

# transcript.md: the task's Claude sessions (main agent + subagents) as Markdown with local times, read from
# Claude Code's own session files. The container's ~/.claude/projects is bind-mounted at $HUB/sessions/<project>.
# Built on the host, only when asked for (proj transcript). archive_task deletes the session files; then the log's steps do.
# Secrets go out before a text is cut, so no part of one is left: known values (secret_values), then known formats.
TRANSCRIPT_JQ='
  ($ENV.AGENT_HUB_REDACT // "" | split("\n") | map(select(length >= 12)) | sort_by(-length)) as $secrets
  | def red: reduce $secrets[] as $v (.; split($v) | join("[REDACTED]"))
      | gsub("(gh[a-z]_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16}|(?<![A-Za-z0-9])sk-(?=[a-z_-]*[A-Z0-9])[A-Za-z0-9_-]{16,})"; "[REDACTED]");
  def clip: red | gsub("\\s+"; " ") | .[0:160];
  def body: if type == "string" then . elif type == "array" then map(.text? // empty) | join("\n") else "" end;
  [.[] | select((.type == "user" or .type == "assistant") and (.sessionId as $s | $sids | index($s)) and (.isMeta | not))]
  | unique_by(.uuid) | sort_by(.timestamp)
  | (map(.message.content | arrays | .[] | select(.type == "tool_use")
         | {key: .id, value: ((.input.subagent_type // .name) + (if .input.description then " (\(.input.description))" else "" end))})
     | from_entries) as $uses
  | (map(select((.toolUseResult | objects | .agentId) != null)
         | {key: .toolUseResult.agentId, value: $uses[.message.content[0].tool_use_id?]}) | from_entries) as $agents
  | .[]
  | (if .isSidechain then "subagent \($agents[.agentId // ""] // .agentId // "?")" elif .type == "assistant" then "agent"
      elif ([.message.content | arrays | .[] | select(.type == "tool_result")] | length) > 0 then "tool" else "user" end) as $who
  | (.message.content
     | if type == "string" then .
       else map(
         if .type == "text" then .text
         elif .type == "tool_use" then "→ \(.name): \(.input | (.command // .file_path // .pattern // .description // .prompt // .url // tostring) | clip)"
         elif .type == "tool_result" then (.content | body) as $r
           | if $r != "" and ($r | length) <= 300 and ($r | split("\n") | length) <= 3 then "← \($r | clip)" else empty end
         else empty end) | join("\n") end) as $text
  | ($text | red) as $text
  | select($text != "")
  | "**\(.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M:%S")) · \($who)**\n\($text)\n"
  | gsub("(sk-ant-|ghp_|gho_|ghs_|ghu_|github_pat_)[A-Za-z0-9_-]+"; "[REDACTED]")
  | gsub("(?<k>[A-Z_]*(TOKEN|SECRET|PASSWORD|API_KEY))=[^\\s]+"; "\(.k)=[REDACTED]")'

secret_values() { # secret_values <project> [account]...: the values its container knows as secrets, and the Claude tokens of these
  # accounts, one per line, for redaction only (never print)
  local p="$1" a f; a="$(github_dir)"
  # echo: a token file may end without a newline, and two values on one line would match nothing.
  for f in "$a/gh.token" "$(relay_token_file "$1")" "$HUB"/helpers/codex/*/relay.token; do cat "$f" 2>/dev/null || true; echo; done
  sed -nE 's/^(export )?[A-Za-z0-9_]*(TOKEN|SECRET|PASSWORD|API_?KEY|CREDENTIAL)[A-Za-z0-9_]*=//p' "$a/git.env" 2>/dev/null \
    | sed -E "s/^\"(.*)\"\$/\\1/; s/^'(.*)'\$/\\1/" || true
  jq -r '.env // {} | to_entries[] | select(.key | test("TOKEN|SECRET|PASSWORD|API_?KEY|CREDENTIAL"; "i")) | .value | strings' "$(settings_file "$p")" 2>/dev/null || true
  shift; for f in "$@"; do cat "$(account_dir "$f")/claude.token" 2>/dev/null || true; echo; done
}

session_ids() { { task_log "$1" || true; } | jq -r 'select(.type == "system" and .subtype == "init") | .session_id' 2>/dev/null | sort -u; }

transcript_md() { # transcript_md <task dir>: prints the Markdown; fails when no session file is found
  local d="$1" dir sids s
  # Codex keeps its threads in its own account, and an archived task has no session files: the task log is the record.
  if [ "$(meta "$d" AGENT)" = codex ] || archived "$d"; then
    [ -s "$d/log.jsonl" ] || archived "$d" || return 1
    printf '# Task %s (%s, %s)\n\n## Prompts\n\n' "$(basename "$d")" "$(meta "$d" PROJECT)" \
      "$([ "$(meta "$d" AGENT)" = codex ] && echo codex || echo "archived: steps from the task log")"
    cat "$d/prompts.log" 2>/dev/null || true
    printf '## Steps\n\n'
    task_log "$d" | jq -r "$LOG_JQ" 2>/dev/null | sed -E 's/(sk-ant-|ghp_|gho_|ghs_|ghu_|github_pat_)[A-Za-z0-9_-]+/[REDACTED]/g'
    return 0
  fi
  dir="$HUB/sessions/$(meta "$d" PROJECT)"
  # Every run (first and each proj reply) logs its session id; a resume may keep or change it.
  sids="$(session_ids "$d")"
  [ -n "$sids" ] || return 1
  set --
  for s in $sids; do set -- "$@" -e "\"sessionId\":\"$s\""; done
  # Every file holding a record of these sessions: main transcript and subagent transcripts alike.
  [ -n "$(grep -rlF --include='*.jsonl' "$@" "$dir" 2>/dev/null | head -1)" ] || return 1
  printf '# Task %s (%s)\n\n' "$(basename "$d")" "$(meta "$d" PROJECT)"
  grep -rlF --null --include='*.jsonl' "$@" "$dir" \
    | AGENT_HUB_REDACT="$(secret_values "$(meta "$d" PROJECT)" $(sed -n 's/^ACCOUNT=//p' "$d/meta" | sort -u))" xargs -0 jq -rs --argjson sids "$(printf '%s\n' "$sids" | jq -R . | jq -s .)" "$TRANSCRIPT_JQ"
}

cmd_transcript() {
  local d
  [ -n "${1:-}" ] || die "usage: proj transcript <task>"
  d="$(task_dir "$1")"
  # The full one, written before the task was archived, is better than what the log still gives.
  if archived "$d" && [ -s "$d/transcript.md" ] && [ ! "$d/exit" -nt "$d/transcript.md" ] && ! grep -q '^No session records found' "$d/transcript.md"; then
    tilde "$d/transcript.md"; echo; return
  fi
  transcript_md "$d" > "$d/transcript.md.tmp" \
    || { rm -f "$d/transcript.md.tmp"; die "no session records for $1 in $(tilde "$HUB/sessions/$(meta "$d" PROJECT)") (task started before the sessions mount? proj up $(meta "$d" PROJECT))"; }
  mv "$d/transcript.md.tmp" "$d/transcript.md"
  echo "$(tilde "$d/transcript.md")"
}

wait_task() { # wait_task <task dir> <timeout s>: returns 0 when finished, 3 on timeout
  local d="$1" timeout="$2" waited=0 state
  while :; do
    state="$(task_state "$d")"
    # A just-launched task has no pid yet and reads as lost; give it 30s to start.
    [ "$state" = running ] || { [ "$state" = lost ] && [ "$waited" -lt 30 ]; } || return 0
    [ "$waited" -lt "$timeout" ] || return 3
    sleep 5; waited=$((waited + 5))
  done
}

cmd_wait() {
  local d
  [ -n "${1:-}" ] || die "usage: proj wait <task> [timeout-seconds, default 1800]"
  local id="$1" secs="${2:-1800}" rc=0 QUEUE_TASK="" QUEUE_LEFT=""
  case "$id" in q[0-9]*) if [ -d "$HUB/queue/$id" ]; then
    queue_wait "$id" "$secs" || rc=$?
    case "$rc" in 0) id="$QUEUE_TASK"; secs="$QUEUE_LEFT" ;; 3) echo "$id still waits after ${secs}s: $(head -1 "$HUB/queue/$id/out")"; return 3 ;; *) cmd_status "$id"; return 1 ;; esac
  fi ;; esac
  d="$(task_dir "$id")"
  if ! wait_task "$d" "$secs"; then
    echo "$id still running after ${secs}s (proj wait $id again, or proj logs $id)"
    return 3
  fi
  cmd_status "$id"
}
