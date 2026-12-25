#!/bin/bash
# bin/proj and lib/: one test file per lib file in tests/proj/, run at the same time.
#   bash tests/proj.test.sh [name...]     all, or only e.g. tasks worktrees
set -uo pipefail
dir="$(cd "$(dirname "$0")" && pwd)/proj"; out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
[ $# -gt 0 ] || set -- $(cd "$dir" && ls *.test.sh | sed 's/\.test\.sh$//')
for n in "$@"; do
  [ -f "$dir/$n.test.sh" ] || { echo "no such test: $n (tests/proj/)" >&2; exit 64; }
  { /bin/bash "$dir/$n.test.sh" > "$out/$n" 2>&1; echo $? > "$out/$n.rc"; } &
done
wait
bad=""
for n in "$@"; do
  echo "== $n"; cat "$out/$n"
  [ "$(cat "$out/$n.rc")" = 0 ] || bad="$bad $n"   # also a script that stopped before its end
done
[ -z "$bad" ] && echo "all passed" || { echo "failed:$bad"; exit 1; }
