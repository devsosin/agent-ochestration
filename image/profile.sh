# Exports the account tokens that compose mounts as secrets. Sourced by agent-run and bash shells.
# A task on another Claude account than the container's gets its token from proj, with AGENT_HUB_TASK_ACCOUNT set: keep it.
if [ -z "${AGENT_HUB_TASK_ACCOUNT:-}" ] && [ -s /run/secrets/claude_token ]; then
  CLAUDE_CODE_OAUTH_TOKEN="$(cat /run/secrets/claude_token)"; export CLAUDE_CODE_OAUTH_TOKEN
fi
if [ -s /run/secrets/gh_token ]; then
  GH_TOKEN="$(cat /run/secrets/gh_token)"; export GH_TOKEN
fi
# A login shell resets PATH: builds and tests must still wait for their turn (shim, heavy).
case ":$PATH:" in *:/usr/local/lib/agent-hub/shims:*) ;; *) PATH="/usr/local/lib/agent-hub/shims:$PATH"; export PATH ;; esac
