# Exports the GitHub token that compose mounts as a secret. Sourced by agent-run and bash shells. The Claude token and the
# Codex login (CODEX_HOME) are in the environment already: proj gives them to each task and shell.
if [ -s /run/secrets/gh_token ]; then
  GH_TOKEN="$(cat /run/secrets/gh_token)"; export GH_TOKEN
fi
# A login shell resets PATH: builds and tests must still wait for their turn (shim, heavy).
case ":$PATH:" in *:/usr/local/lib/agent-hub/shims:*) ;; *) PATH="/usr/local/lib/agent-hub/shims:$PATH"; export PATH ;; esac
