#!/bin/bash
# lib/actions.sh. Alone: bash tests/proj.test.sh actions
. "$(dirname "$0")/setup.sh"

# Actions settings: names the workflows read vs names registered (fake gh; values never asked for).
w="$(mktemp -d)"; git init -q "$w"; git -C "$w" remote add origin https://github.com/o/shop.git; mkdir -p "$w/.github/workflows"
cat > "$w/.github/workflows/cd.yml" <<'YML'
# Settings: a variable is read as vars.NAME, a secret as secrets.NAME
env: { USER: "${{ vars.DOCKERHUB_USERNAME }}", HOST: "${{ secrets.EC2_HOST }}", DIR: "${{ vars.DEPLOY_DIR }}" }
run: echo "${{ vars.DOCKER_SUDO || 'false' }}" "${{ vars.AWS_ROLE_ARN != '' }}"
steps: [{ with: { password: "${{ secrets.DOCKERHUB_TOKEN }}", token: "${{ secrets.GITHUB_TOKEN }}", key: "${{ secrets.EC2_SSH_KEY }}" } }]
YML
gh() {
  case "$*" in
    "variable list -R o/shop --json"*) echo DOCKERHUB_USERNAME ;;
    "secret list -R o/shop --json"*) printf 'DOCKERHUB_TOKEN\nDEPLOY_DIR\n' ;;
    "api repos/o/shop/environments"*) echo prod ;;
    "secret list -R o/shop -e prod"*) echo EC2_HOST ;;
    *value*) echo "VALUE ASKED: $*" ;;
    *organization-*) echo '{"message":"Validation Failed","status":"422"}'; return 1 ;;
    *) return 0 ;;
  esac
}
cp "$(env_file demo)" "$w.env.bak"; set_var demo PROJECT_DIR "$w"
out="$(cmd_actions demo 2>&1)" && rc=0 || rc=$?
check "actions: repo variable found" yes "$(printf '%s\n' "$out" | grep -qE '^ok +vars +DOCKERHUB_USERNAME +repo' && echo yes || echo no)"
check "actions: environment secret found" yes "$(printf '%s\n' "$out" | grep -qE '^ok +secrets +EC2_HOST +env:prod' && echo yes || echo no)"
check "actions: variable registered as secret" yes "$(printf '%s\n' "$out" | grep -qE '^WRONG +vars +DEPLOY_DIR .*as secret' && echo yes || echo no)"
check "actions: missing secret listed" yes "$(printf '%s\n' "$out" | grep -qE '^MISSING +secrets +EC2_SSH_KEY' && echo yes || echo no)"
check "actions: GITHUB_TOKEN is built in" no "$(printf '%s\n' "$out" | grep -q GITHUB_TOKEN && echo yes || echo no)"
check "actions: exit 1 when something is missing" 1 "$rc"
check "actions: defaulted variable is not missing" yes "$(printf '%s\n' "$out" | grep -qE '^default +vars +DOCKER_SUDO' && echo yes || echo no)"
check "actions: optional variable is not missing" yes "$(printf '%s\n' "$out" | grep -qE '^default +vars +AWS_ROLE_ARN' && echo yes || echo no)"
check "actions: commented example names skipped" no "$(printf '%s\n' "$out" | grep -qE ' NAME( |$)' && echo yes || echo no)"
check "actions: API error body is not a name" no "$(printf '%s\n' "$out" | grep -q 'Validation' && echo yes || echo no)"
check "actions: no value asked" no "$(printf '%s\n' "$out" | grep -q 'VALUE ASKED' && echo yes || echo no)"
unset -f gh; cp "$w.env.bak" "$(env_file demo)"; rm -rf "$w" "$w.env.bak"

finish
