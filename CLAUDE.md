# mac-agent (agent-hub)

Tooling that runs one coding-agent container per project on an always-on Mac mini (M4, 16 GB, 2 TB, OrbStack). A hub Claude Code session on the Mac mini host dispatches work to those containers through `bin/proj`; the user reviews results in VS Code (Remote-SSH or vscode.dev tunnel) from any device. Project type: new tool (shell CLI + container image). Design and decisions: `docs/architecture.md`.

Git repository: `devsosin/agent-ochestration` (public — never commit tokens, hostnames, or internal IPs).

## 1. Layout

```text
mac-agent/
├── bin/proj                 # CLI entry: settings, help, dispatch (bash 3.2-compatible)
├── lib/                     # its commands, one file per topic; the "#?" lines on top are the help. core.sh: shared helpers
├── image/                   # Agent image: Dockerfile (targets base, web, rust, rust-web) + files copied into it
│   ├── managed-settings.json  # default managed settings; bin/proj copies it per project (harness switch AGENT_HUB_HARNESS)
│   ├── settings/            # permission + hook profiles: common.json + one team file (dev, marketing), merged per project
│   ├── hooks/               # guard (.env, Codex logins, folder, settings, secrets, merge gate), secrets (denies printing tokens, redacts tool output and log.jsonl), pr-check (dev, tasks given an issue: link in the PR, issue updated before the end), cli-guard (Codex calls → guard), context-stop (tells a task at 90% of `TASK_CONTEXT_MAX` (200k) and at the limit to commit, note what is left in the plan and stop), pause-push (then pushes that task's branch), worklog → /usr/local/lib/agent-hub/hooks
│   ├── agent-run            # loads the GitHub token, then execs claude (web images: with mcp.json)
│   ├── ask-codex            # headless Codex CLI (read-only analysis, --write, --image; --task runs proj task --codex)
│   ├── heavy, shim          # machine-wide queue for builds and tests; shim = cargo and pnpm on PATH
│   ├── relay                # reads Relay with the project's read-only key (proj relay)
│   ├── agent-usage          # Codex plan limits without a model call (proj usage --refresh)
│   ├── codex-requirements.toml  # Codex system config: managed guard hook
│   ├── plugin-dirs          # harness + local-source plugins → agent-run --plugin-dir (no plugin cache)
│   ├── mcp.json             # Playwright MCP (web, rust-web)
│   ├── install-web          # Playwright MCP + Chromium + Korean fonts (web layer)
│   ├── profile.sh           # exports tokens from /run/secrets for shells
│   └── gitconfig            # gh credential helper, ssh→https rewrite, safe.directory
├── compose/project.yml      # one compose project per registered project (proj-<name>)
├── dockerproxy/           # Docker API proxy sidecar (compose service `docker`): server.py + Dockerfile, stdlib Python
├── hub/                     # main agent: CLAUDE.md (its operating guide, linked into ~/.agent-hub/hub) + guides/ (relay, codex: shown by hub-notes at first use) + settings.json (permissions, hooks) + hooks/hub-notes (shows and keeps HUB.md per project, with the Relay documents it names)
├── tests/proj.test.sh       # runs tests/proj/<name>.test.sh, one per lib/<name>.sh (cli: bin/proj itself)
├── tests/hooks.test.sh      # agent hooks against fake hook input
├── tests/hub.test.sh        # hub agent hook (hub-notes)
├── tests/heavy.test.sh      # build queue and cargo/pnpm shim
├── tests/ask.test.sh        # ask-codex / proj ask against a fake codex
├── tests/dockerproxy_test.py  # proxy rules against a fake daemon
└── docs/                    # Korean, compact: architecture, decisions, accounts, proj, setup-macmini, cli-auth-setup
```

Runtime state lives outside the repo (never commit it):

| Path (host) | Contents |
|---|---|
| `~/.agent-hub/config` | optional overrides: `WORKSPACE_ROOT`, `HARNESS_DIR`, `HUB_ACCOUNT`, `MAX_TASKS`, `TASK_CONTEXT_MAX`, `USAGE_PLAN_MAX`, `LARGE_SLOTS`, `QUEUE_POLL`, `HEAVY_SLOTS`, `ASK_DIRS`, `CLEAN_HOURS`, `LOG_DAYS`, `BROWSER_DAYS`, `BUILD_DAYS`, `RELAY_URL`, `RELAY_AUTH_FILE` |
| `~/.agent-hub/accounts/<alias>/`, `github/` | `claude.token` per Claude account; one `gh.token` and `git.env` (commit name) for all projects (`proj github`) — secrets, mode 700/600. No project has an account: each run gets one from `proj` (`lib/slots.sh`) |
| `~/.agent-hub/helpers/codex/<name>/` | helper accounts: one ChatGPT OAuth login each (`proj helper login`), optionally a Relay key of its own (`relay.token`, `proj helper relay`); all of them mounted writable at `/var/agent-hub/codex` in every project (shared by mounting, never copied), each run gets the least used one as `CODEX_HOME` |
| `~/.agent-hub/projects/<name>.env` | compose variables for one project |
| `~/.agent-hub/projects/<name>.managed-settings.json` | that project's plugins (`env.AGENT_HUB_PLUGINS`, remote sources in `enabledPlugins`) + `env` (`proj plugin`) + profile rules (`proj profile`), mounted read-only at `/etc/claude-code/managed-settings.json` |
| `~/.agent-hub/plugins/<marketplace>/` | plugin marketplace clones (`proj plugin source add`), mounted read-only at `/opt/plugins` |
| `~/.agent-hub/tasks/<name>/asks/<id>/`, `ask.log` | `proj ask` calls (`tasks/_/asks/` for `--dir`): `prompt.txt`, `answer.md`, generated images (container: `/var/agent-hub/tasks/asks/<id>/`) |
| `~/.agent-hub/tasks/<name>/<id>/` | `prompt.txt`, `log.jsonl`, `meta`, `pid`, `exit` (mounted at `/var/agent-hub/tasks` in that project's container), `transcript.md` (built on the host, only by `proj transcript`); `LOG_DAYS` after the end `log.jsonl.gz` (read logs with `task_log`); `--codex` tasks: `AGENT=codex` in `meta`, Codex JSON events in `log.jsonl`, `codex-prompt.txt`, `result.md` |
| `~/.agent-hub/sessions/<name>/` | Claude Code session files of that project's container (bind mount of `/home/node/.claude/projects`), source of `transcript.md`; a task's files go when its log is archived (`LOG_DAYS`) |
| `~/.agent-hub/usage/<alias>.jsonl`, `usage/helpers/<tool>.<name>.jsonl` | latest Claude rate-limit probe per Claude account; Codex plan limits per helper account (`proj usage --refresh`, `image/agent-usage`) |
| `~/.agent-hub/usage/history.tsv`, `slots/`, `queue/<id>/` | what finished tasks used of the limits; lock and places of starting tasks; tasks waiting for room (`lib/slots.sh`) |
| `~/.agent-hub/idle.log`, `clean.stamp`, `browsers.stamp`, `builds.stamp` | `proj idle` runs from launchd (`com.agent-hub.idle`); last automatic cleanup of worktrees and logs, of unused Playwright browsers, and of unused build folders |
| `~/.agent-hub/hub-settings.json` | `hub/settings.json` with paths rewritten for `WORKSPACE_ROOT`/`AGENT_HUB_HOME` (`proj hub run`) |
| `~/.agent-hub/hub/` | hub working dir (`CLAUDE.md` symlink, `hub.log`); launchd: `~/Library/LaunchAgents/com.agent-hub.hub.plist` |
| `~/.agent-hub/hub/projects/<name>/HUB.md` | what the hub needs to direct that project today (current state, what the user stressed, needed facts; no history), written by the hub (not in the checkout: an edited, committed file there blocks `proj task`); `hub/.notes-state/` holds which chat has seen which version, `hub/.relay-cache/` the last copies of Relay documents named by `relay:` lines |
| `~/.claude-<alias>/` | host Claude config per account (full login, used by the hub) |
| `~/workspace/<name>/` (`WORKSPACE_ROOT`) | project checkout (tasks run here on `agent/<id>`); `--worktree` tasks in `.worktrees/<id>/` |
| `~/workspace/refs/<repo>/` | reference repo clones (`proj ref`), pulled on the host before each task run; mounted read-only at `/refs/<repo>` only in projects listing them (`REFS` in `<name>.env`, compose override `<name>.refs.yml`) |
| `~/.agent-hub/projects/<name>.relay.token` | that project's read-only Relay key (compose secret; empty while off) |
| `~/workspace/harness/` (`HARNESS_DIR`) | harness plugin source (`devsosin/harness`), mounted read-only, pulled before each task, loaded with `agent-run --plugin-dir` (no plugin cache) |

## 2. Sources of truth

1. User decisions in `docs/decisions.md` — read it only when changing behavior it covers; add a row for each new user decision.
2. `docs/*.md`.
3. Code — what actually runs. If code and docs differ, ask which is right and fix the other in the same change.

## 3. Rules

- GitHub: repo creation and other admin actions use the host `gh` login (`proj new --create`); containers only get the shared fine-grained token without Administration.
- `hub/settings.json` is the hub's permission boundary: widen it only with the user's agreement, and keep the deny on `~/.agent-hub/accounts/**`.
- Project containers never get the Docker socket, host `~/.ssh`, or the hub's Claude login — whoever holds the socket controls every bind-mountable path under `/Users`. They use host Docker only through their own `docker` proxy service (`dockerproxy/server.py`), which limits them to objects labelled `agent-hub.project=<name>` and bind mounts inside the project dir. Widen its rules only with the user's agreement; never label the `agent` or `docker` services, and never let a project write `agent-hub:*` images.
- Mount the project dir at the same absolute path in the container — git worktrees store absolute paths, and the host (VS Code, hub) must open worktrees the container created.
- `bin/proj` and `lib/` must run on macOS `/bin/bash` 3.2: no `${x,,}`, associative arrays, `mapfile`.
- `proj rm` removes the project's containers, its Claude config and build volumes (`proj build-dir`), and the containers/networks/volumes labelled `agent-hub.project=<name>` (user decision: projects keep their compose/seed so these can be re-created). Never delete a project directory (except `--purge` checks), unlabelled volumes, or the shared `cargo-*`, `agent-hub-slots` and `agent-hub-browsers` volumes from code.
- No unscoped `docker system prune` / `volume prune` — it deletes other projects' data. Clean up per compose project (`harness:cleanup`).
- Secrets: never print token values or write them to logs, commits, or chat. Read them only from `/run/secrets` inside containers.

## 4. Build & test

```bash
bash tests/proj.test.sh [tasks …]       # bin/proj and lib/: all, or only the named files
bash tests/hooks.test.sh                # agent hooks (guard, worklog)
bash tests/hub.test.sh                  # hub agent hook (hub-notes)
bash tests/heavy.test.sh                # build queue, cargo/pnpm shim (queue part needs flock)
bash tests/ask.test.sh                  # ask-codex / proj ask (fake codex)
python3 tests/dockerproxy_test.py       # Docker proxy rules (fake daemon)
bin/proj build                          # builds agent-hub:base, web, rust, rust-web, dockerproxy
```

Smoke test without touching real state (scratch dirs, fake token; task fails on auth but exercises the pipeline):

```bash
export AGENT_HUB_HOME=$(mktemp -d) WORKSPACE_ROOT=$(mktemp -d)
bin/proj new smoke --image agent-hub:base   # after `proj account add test`
bin/proj task smoke "say hi" && bin/proj status
bin/proj rm smoke
```

`shellcheck` is not installed on the dev MacBook (not verified).

## 5. Workflow

- harness skills (`github-issue`, `implement`, `github-pr`) once the repo has a remote. Commit only when the user asks.
- Changes to `proj` commands update their `#?` help lines and `docs/proj.md` in the same change. A new command is a function `cmd_<name>` in a `lib/` file; `bin/proj` needs no edit.

## 6. Documentation

- `docs/` prose in Korean, compact (tables and short lists). Identifiers, paths, commands stay as they are.
- This file stays in English and points to docs instead of copying them.
