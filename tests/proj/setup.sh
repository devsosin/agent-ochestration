# Sourced by every test here: bin/proj on an empty state folder, with one registered project "demo".
# Runs under macOS /bin/bash 3.2 on purpose.
set -euo pipefail
AGENT_HUB_HOME="$(mktemp -d)"; export AGENT_HUB_HOME
trap 'rm -rf "$AGENT_HUB_HOME"' EXIT
. "$(dirname "${BASH_SOURCE[0]}")/../../bin/proj"
mkdir -p "$HUB/projects" "$HUB/tasks/demo"; printf 'PROJECT_NAME=demo\n' > "$(env_file demo)"

fails=0
check() { # check <description> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi
}
finish() { [ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }; }
