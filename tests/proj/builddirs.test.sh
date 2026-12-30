#!/bin/bash
# lib/builddirs.sh. Alone: bash tests/proj.test.sh builddirs
. "$(dirname "$0")/setup.sh"

printf 'PROJECT_DIR=/w/a\nIMAGE=agent-hub:rust\n' > "$(env_file Rs.a)"; printf 'PROJECT_DIR=/w/b\nIMAGE=agent-hub:web\n' > "$(env_file web)"
log="$HUB/docker.log"; : > "$log"
docker() { echo "$*" >> "$log"; }
running_tasks() { :; }
check "none: no override file" "none " "$(cmd_build-dir Rs.a) $(build_override Rs.a)"
( cmd_build-dir Rs.a /usr/local/cargo/app-build/ cache app-build ) >/dev/null
check "folders are kept, each once" "app-build cache" "$(project_var Rs.a BUILD_DIRS)"
check "compose gets the override with a volume per folder" "      - build-app-build:/usr/local/cargo/app-build|      - build-cache:/usr/local/cargo/cache|  build-app-build:|  build-cache:|" "$(grep build- "$(build_file Rs.a)" | tr '\n' '|')"
check "the container is re-created with it, then the volume belongs to node" "1 2" "$(grep -c "^compose .*-f $(build_file Rs.a) up -d" "$log") $(grep -c '^exec -u root proj-rs-a-agent-1 chown node:node /usr/local/cargo/' "$log")"
check "shown with the volume" "/usr/local/cargo/app-build  (volume proj-rs-a_build-app-build)" "$(cmd_build-dir Rs.a | head -1)"
check "refused: cargo's own, a path, not Rust, a running task" "own folder folder Rust 75" "$( (cmd_build-dir Rs.a registry) 2>&1 | grep -o 'own$' || true) $( (cmd_build-dir Rs.a a/b) 2>&1 | grep -o folder || true) $( (cmd_build-dir Rs.a ../x) 2>&1 | grep -o folder || true) $( (cmd_build-dir web x) 2>&1 | grep -o Rust || true) $( (running_tasks() { echo t; }; cmd_build-dir Rs.a y) >/dev/null 2>&1 || echo $?)"
check "a refused call changes nothing" "app-build cache" "$(project_var Rs.a BUILD_DIRS)"
check "less folders: the volume stays and is named" "docker volume rm proj-rs-a_build-cache" "$(cmd_build-dir Rs.a app-build | grep -o 'docker volume rm .*')"

# Unused build folders: only cargo's own layout, only old ones.
b="$(mktemp -d)"; h=1234567890abcd
mkdir -p "$b/ab/$h/debug" "$b/cd/$h/debug" "$b/ef/$h/debug" "$b/ab/other" "$b/debug/$h" "$b/12/${h}e"
for f in "ab/$h/debug/x" "cd/$h/debug/x" "ef/$h/debug/x" ab/other/x "debug/$h/x" "12/${h}e/x"; do echo x > "$b/$f"; touch -t 202001010000 "$b/$f"; done
touch -a "$b/cd/$h/debug/x"
find "$b" -type d -exec touch -t 202001010000 {} +; touch "$b/ef/$h"
check "clean: the unused one goes" "removed build folder ab/$h" "$(sh -c "$BUILD_CLEAN_SH" sh "$b" 3 | sed 's/ (.*//')"
check "clean: read lately, new, and everything else stays" "12/${h}e/x ab/other/x cd/$h/debug/x debug/$h/x ef/$h/debug/x" "$(cd "$b" && echo $(find . -type f | sed 's,^\./,,' | LC_ALL=C sort))"
rm -rf "$b"
runs() { : > "$log"; builds_clean; grep -c '^run .*-v proj-rs-a_build-app-build:/build agent-hub:rust' "$log" || true; }
check "clean: BUILD_DAYS=0 turns it off, else once a day" "0 1 0" "$(BUILD_DAYS=0; runs) $(runs) $(runs)"
( cmd_build-dir Rs.a off ) >/dev/null
check "off: no override any more" " no" "$(project_var Rs.a BUILD_DIRS) $([ -f "$(build_file Rs.a)" ] && echo yes || echo no)"

finish
