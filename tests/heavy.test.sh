#!/bin/bash
# Turn-taking of builds and tests (image/heavy) and the cargo/pnpm shim that puts them in the queue.
set -euo pipefail
I="$(cd "$(dirname "$0")/../image" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$2', got '$3'"; fails=$((fails + 1)); fi; }

# Shim: which lane a command gets. `heavy` and the real tools are fakes.
mkdir -p "$T/shims" "$T/real" "$T/fake"
ln -s "$I/shim" "$T/shims/cargo"; ln -s "$I/shim" "$T/shims/pnpm"
printf '#!/bin/sh\n[ "$1" = --narrow ] && echo narrow || echo full\n' > "$T/fake/heavy"
for n in cargo pnpm; do printf '#!/bin/sh\necho "direct $*"\n' > "$T/real/$n"; done
printf '#!/bin/sh\necho "corepack $*"\n' > "$T/fake/corepack"
chmod +x "$T/fake/"* "$T/real/"*
lane() { PATH="$T/shims:$T/real:$PATH" HEAVY_BIN="$T/fake/heavy" "$@" | cut -d' ' -f1; }
for c in "cargo test --workspace" "cargo clippy --workspace --all-targets -- -D warnings" "cargo +nightly --locked build" \
  "cargo test some_name" "cargo sqlx prepare --check" "cargo nextest run" "pnpm test" "pnpm run build" "pnpm -r build" \
  "pnpm --filter mall test" "pnpm e2e" "pnpm vitest --run" "pnpm exec playwright test"; do
  check "full: $c" full "$(lane $c)"
done
for c in "cargo check --workspace" "cargo test -p api name" "cargo clippy --quiet -p a -p b --all-targets -- -D warnings" \
  "pnpm vitest related --run src/a.ts" "pnpm vitest --run --changed" "pnpm test src/a.test.ts" \
  "pnpm e2e tests/e2e/login.spec.ts --project=desktop" "pnpm exec playwright test tests/e2e/a.spec.ts"; do
  check "narrow: $c" narrow "$(lane $c)"
done
for c in "cargo run -p api" "cargo fmt --check" "cargo metadata --no-deps" "cargo --version" "cargo test --help" "cargo sqlx migrate run" \
  "cargo check --workspace --message-format=json" "pnpm install --frozen-lockfile" "pnpm dev:mock" "pnpm run dev" "pnpm lint" \
  "pnpm typecheck" "pnpm build --watch" "pnpm exec playwright install" "pnpm"; do
  check "not queued: $c" direct "$(lane $c)"
done
check "arguments reach the tool unchanged" 'direct lint a b --x=1 2' "$(PATH="$T/shims:$T/real:$PATH" pnpm lint "a b" --x=1 2)"
check "pnpm that is not installed comes from corepack" "corepack pnpm lint" "$(PATH="$T/shims:$T/fake:/usr/bin:/bin" pnpm lint)"

command -v flock >/dev/null 2>&1 || { echo "skip queue checks: no flock"; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"; exit "$fails"; }

mkdir "$T/slots"; export HEAVY_DIR="$T/slots" HEAVY_LOG="$T/heavy.log"; unset HEAVY_SLOTS AGENT_HUB_HEAVY_HELD
heavy="$I/heavy"
# A job that notes how many of its kind run at the same time.
cat > "$T/job" <<'EOS'
#!/bin/sh
: > "$1/run.$$"; ls "$1" | grep -c '^run' >> "$1/peak"; sleep 0.4; rm "$1/run.$$"
EOS
chmod +x "$T/job"
peak() { # peak <jobs>: the most jobs at once
  rm -rf "$T/p"; mkdir "$T/p"; local i
  for i in $(seq "$1"); do "$heavy" "$T/job" "$T/p" 2>/dev/null & done; wait
  echo "$(wc -l < "$T/p/peak" | tr -d ' ') $(sort -n "$T/p/peak" | tail -1)"
}
check "default: two at a time" "4 2" "$(peak 4)"
export HEAVY_SLOTS=1
check "one at a time, all of them run" "4 1" "$(peak 4)"
check "HEAVY_SLOTS=0: no queue" "" "$(HEAVY_SLOTS=0 "$heavy" sh -c 'echo "$AGENT_HUB_HEAVY_HELD"')"
rc=0; "$heavy" sh -c 'exit 7' || rc=$?; check "exit code" 7 "$rc"
check "stdin reaches the command" hi "$(echo hi | "$heavy" cat)"
check "a command inside does not wait for itself" ok "$(timeout 5 "$heavy" "$heavy" echo ok)"

"$heavy" sleep 2 & long=$!; sleep 0.3
check "a narrow check does not wait for a full one" ok "$(timeout 1 "$heavy" --narrow echo ok)"
printf '600\n1200\n' > "$HEAVY_DIR/full.times"
r="$(HEAVY_WAIT=1 "$heavy" echo ok 2>&1)"
check "waiting tells the place and the time" yes "$(printf '%s\n' "$r" | grep -q '(1 ahead, about 15 min)' && echo yes || echo no)"
check "waiting says so, and gives up after HEAVY_WAIT" "yes yes yes" "$(for p in 'do not stop or repeat' 'running now' '^ok$'; do printf '%s\n' "$r" | grep -q "$p" && echo yes || echo no; done | tr '\n' ' ' | sed 's/ $//')"
wait "$long"
"$heavy" sleep 15 & k=$!; sleep 0.3; c="$(pgrep -P "$k")"; kill "$k" "$c"; wait "$k" 2>/dev/null || true
check "a killed command gives its slot back" ok "$(timeout 3 "$heavy" echo ok)"
"$heavy" sh -c 'sleep 20 >/dev/null 2>&1 & echo $! > '"$T/bg"
check "a process left in the background does not keep the slot" ok "$(timeout 3 "$heavy" echo ok)"; kill "$(cat "$T/bg")"
check "log: lane, times, exit code, no arguments" 1 "$("$heavy" echo test SECRET=x >/dev/null; tail -1 "$HEAVY_LOG" | grep -cE '^[0-9-]+ [0-9:]+ full wait=[0-9]+ run=[0-9]+ exit=0 echo test$')"
check "no volume: just runs" ok "$(HEAVY_DIR="$T/none" "$heavy" echo ok 2>&1)"

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
