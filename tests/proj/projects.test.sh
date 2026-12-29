#!/bin/bash
# lib/projects.sh. Alone: bash tests/proj.test.sh projects
. "$(dirname "$0")/setup.sh"

# Aliases replace their line in the env file.
cmd_alias demo 스모크 >/dev/null; cmd_alias demo 데모 >/dev/null
check "alias is replaced, not duplicated" "데모" "$(project_var demo ALIAS)"
check "one alias line" 1 "$(grep -c '^ALIAS=' "$(env_file demo)")"

# --purge refuses while work exists only locally.
r="$(mktemp -d)"; git -C "$r" init -q -b main
git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
check "local-only commit is unsaved work" 1 "$(unsaved_work "$r" | grep -c 'on no remote')"
touch "$r/new.txt"
check "uncommitted file is unsaved work" 1 "$(unsaved_work "$r" | grep -c uncommitted)"
rm -rf "$r"

# Workspaces: repos inside are checked one by one; loose top-level files count as unsaved.
w="$(mktemp -d)"; o="$(mktemp -d)"
git init -q --bare "$o/origin.git"
git -C "$w" clone -q "$o/origin.git" api 2>/dev/null
git -C "$w/api" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init && git -C "$w/api" push -q origin HEAD 2>/dev/null
check "is_repo: workspace root is not a repo" no "$(is_repo "$w" && echo yes || echo no)"
check "is_repo: repo inside workspace" yes "$(is_repo "$w/api" && echo yes || echo no)"
check "is_repo: folder inside a repo is not a repo" no "$(mkdir -p "$w/api/src"; is_repo "$w/api/src" && echo yes || echo no)"
check "is_repo: missing folder is not a repo" no "$(is_repo "$w/gone" && echo yes || echo no)"
check "ws_repos lists repo folders" api "$(ws_repos "$w")"
check "clean pushed workspace has nothing unsaved" "" "$(unsaved_work "$w")"
echo notes > "$w/NOTES.md"
check "loose file in workspace is unsaved" 1 "$(unsaved_work "$w" | grep -c 'not in any repo')"
check "uses_rust finds a nested Cargo.toml" yes "$(touch "$w/api/Cargo.toml"; uses_rust "$w" && echo yes || echo no)"
check "uses_rust is false without Cargo.toml" no "$(uses_rust "$o" && echo yes || echo no)"
rm -rf "$w" "$o"

# rm refuses piped consent.
check "rm refuses piped y" "confirmation needed" "$(echo y | (cmd_rm demo 2>&1) | grep -o 'confirmation needed' || true)"

# The same repository under another name (proj new, add).
for u in acme/Web https://github.com/acme/web.git git@github.com:acme/web.git ssh://git@github.com/acme/web https://tok@github.com/acme/web/ ssh://git@github.com:22/acme/web.git; do
  check "repo key: $u" github.com/acme/web "$(repo_key "$u")"
done
check "repo key: another host stays apart" gitlab.com/acme/web "$(repo_key https://gitlab.com/acme/web)"
( ws="$(cd "$(mktemp -d)" && pwd -P)"; WORKSPACE_ROOT="$ws"; REFS_DIR="$ws/refs"; HARNESS_DIR="$ws/harness"; mkdir "$ws/shop"
  mk() { git init -q "$ws/$1"; git -C "$ws/$1" remote add origin "https://github.com/acme/$2"; }
  dc() { echo "dc $*"; }; docker() { :; }; sync_lsp() { :; }; fetch_repo() { [ -d "$1" ] || { echo "cloned $2"; mkdir -p "$1"; }; }
  n() { (cmd_new "$@" --account a) 2>&1 || true; }
  mkdir -p "$(account_dir a)"; echo t > "$(account_dir a)/claude.token"
  mk web web.git; mk web/sub sub; mk shop/api api; mk refs/lib lib; mk harness harness
  check "new: finds the folder under another name and registers it" "1 1 0" "$(o="$(n site --repo git@github.com:Acme/web.git)"; echo "$(echo "$o" | grep -c "project 'web' ready") $(echo "$o" | grep -c '^dc web up') $(echo "$o" | grep -c cloned)")"
  check "new: a registered one is only started" "dc web up -d|already here: project 'web' ($(tilde "$ws/web"))" "$(n site --repo acme/web | tr '\n' '|' | sed 's/|$//')"
  check "new: not while a task runs there" 0 "$( (running_tasks() { echo x; }; n web --repo acme/web) | grep -c '^dc')"
  check "new: a repo inside a workspace opens the workspace" "1 $ws/shop" "$(n api --repo acme/api | grep -c "project 'shop' ready") $(project_var shop PROJECT_DIR)"
  check "new: other repos, submodules, references and the harness are cloned" 4 "$(for r in other sub lib harness; do n "x-$r" --repo "acme/$r"; done | grep -c cloned)"
  check "new: --allow-copy clones" 1 "$(n copy --repo acme/web --allow-copy | grep -c cloned)"
  check "add: says where the repo is" 1 "$( (cmd_add shop web --repo acme/web) 2>&1 | grep -c 'already at .*/web ')"
  mk two-a two; mk two-b two
  check "new: several unregistered folders, the user picks" 1 "$(n two --repo acme/two | grep -c 'two-a two-b. Pick one')"
  check "new: the folder of that name is picked" 1 "$(n two-b --repo acme/two | grep -c "project 'two-b' ready")"
  check "new: then the registered one wins" 1 "$(n two-a --repo acme/two | grep -c "already here: project 'two-b'")"
  # proj rm keeps the plugin settings for the next proj new; --purge does not.
  s="$(settings_file two-b)"; rm_started() { :; }; plug() { jq -r '"\(.env.AGENT_HUB_PLUGINS) \(.env.MODE) \(.env.AGENT_HUB_PROFILE)"' "$s"; }
  check "new: nothing to bring back the first time" 0 "$(n other2 | grep -c 'are back')"
  write_settings two-b '.env.AGENT_HUB_PLUGINS = "pony@mkt" | .env.MODE = "full"'
  check "rm: says the plugin settings are kept" 1 "$( (cmd_rm two-b --yes) 2>&1 | grep -c 'kept: .*plugin settings')"
  check "new after rm: plugins and options are back and shown" "1 1" "$(o="$(n two-b --profile marketing)"; echo "$(echo "$o" | grep -c 'are back') $(echo "$o" | grep -c 'pony@mkt.*MODE=full')")"
  check "new after rm: the profile is the new one" "pony@mkt full marketing" "$(ensure_settings two-b; plug)"
  check "rm --purge: plugin settings go too" no "$( (unsaved_work() { :; }; cmd_rm two-b --purge --yes) >/dev/null 2>&1; [ -e "$s" ] && echo yes || echo no)"
  for p in other2 web shop copy two-b x-other x-sub x-lib x-harness; do rm -f "$(env_file "$p")"; done
  rm -rf "$ws" "$(account_dir a)"; [ "$fails" = 0 ] ) || fails=$((fails + 1))
check "project name refs is reserved" reserved "$( (cmd_new Refs) 2>&1 | grep -o reserved || true)"

# proj build passes an exact Claude Code version, so a cached "latest" layer is not reused.
check "claude code version from npm" 9.8.7 "$( (curl() { echo '{"version":"9.8.7"}'; }; claude_code_latest) )"
check "claude code version: latest when npm fails" latest "$( (curl() { return 22; }; claude_code_latest) )"
check "build passes the version to every image" 4 "$( (docker() { echo "$*"; }; claude_code_latest() { echo 9.8.7; }; cmd_build) | grep -c 'CLAUDE_CODE_VERSION=9.8.7' || true)"
# After the images: replaced images of ours and cache over the limit go, nothing else; an old buildx only warns.
b="$( (docker() { echo "$*"; [ "$1" != buildx ]  || echo "$*" >&2; }; claude_code_latest() { echo 1; }; cmd_build) 2>&1 | grep -v '^build ')"
check "build: exactly these prunes" "image prune -f --filter label=agent-hub.image-rev|buildx prune -f --max-used-space 20gb" "$(printf '%s\n' "$b" | grep prune | paste -sd '|' -)"
check "build: all five images carry the label" 5 "$( (docker() { echo "$*"; }; claude_code_latest() { echo 1; }; cmd_build) | grep -c '^build .*--label agent-hub.image-rev=')"
check "build: a buildx without the option only warns" "0 1" "$( (docker() { [ "$1" != buildx ]; }; claude_code_latest() { echo 1; }; cmd_build >/dev/null 2>"$HUB/warn"; echo "$?") ) $(grep -c 'could not limit the build cache' "$HUB/warn")"
/bin/bash -c '. "$1"; docker() { echo "$*"; [ "$1" != build ]; }; claude_code_latest() { echo 1; }; cmd_build' sh "$REPO_DIR/bin/proj" > "$HUB/failed" 2>&1 || true
check "build: a failed build prunes nothing" "1 0" "$(grep -c '^build ' "$HUB/failed") $(grep -c prune "$HUB/failed" || true)"

# Images by code: Cargo.toml → rust, package.json → web, both → rust-web; switching only adds.
w="$(mktemp -d)"; mkdir -p "$w/api" "$w/fe"
check "image: nothing → base" agent-hub:base "$(image_for "$w")"
touch "$w/fe/package.json"
check "image: package.json → web" agent-hub:web "$(image_for "$w")"
touch "$w/api/Cargo.toml"
check "image: both → rust-web" agent-hub:rust-web "$(image_for "$w")"
check "image: rust only" agent-hub:rust "$(image_for "$w/api")"
check "union: rust + web repo" agent-hub:rust-web "$(image_union agent-hub:rust agent-hub:web)"
check "union: never drops a part" agent-hub:rust "$(image_union agent-hub:rust agent-hub:base)"
check "union: user image kept" my/img:1 "$(image_union my/img:1 agent-hub:rust)"
rm -rf "$w"

# rust-analyzer LSP plugin follows the image, when its marketplace is on the host.
printf 'PROJECT_NAME=lsp\nPROJECT_DIR=/w/lsp\nIMAGE=agent-hub:rust\n' > "$(env_file lsp)"
check "lsp: no marketplace, only a note" "proj plugin source add anthropics/claude-plugins-official" "$(sync_lsp lsp | grep -o 'proj plugin source add anthropics/claude-plugins-official')"
mkdir -p "$PLUGINS_DIR/claude-plugins-official/.claude-plugin"
echo '{"name":"claude-plugins-official","plugins":[{"name":"rust-analyzer-lsp","source":"./plugins/rust-analyzer-lsp","strict":false}]}' > "$PLUGINS_DIR/claude-plugins-official/.claude-plugin/marketplace.json"
mkdir -p "$PLUGINS_DIR/claude-plugins-official/plugins/rust-analyzer-lsp/.claude-plugin"; echo '{"name":"rust-analyzer-lsp"}' > "$PLUGINS_DIR/claude-plugins-official/plugins/rust-analyzer-lsp/.claude-plugin/plugin.json"
sync_lsp lsp >/dev/null
check "lsp: on for rust, loaded from its folder" rust-analyzer-lsp@claude-plugins-official "$(jq -r '.env.AGENT_HUB_PLUGINS' "$(settings_file lsp)")"
check "lsp: second sync changes nothing" "" "$(sync_lsp lsp)"
set_var lsp IMAGE agent-hub:web; sync_lsp lsp
check "lsp: off without rust" null "$(jq -r '.env.AGENT_HUB_PLUGINS' "$(settings_file lsp)")"
check "lsp: harness stays on" 1 "$(jq -r '.env.AGENT_HUB_HARNESS' "$(settings_file lsp)")"
rm -rf "$PLUGINS_DIR/claude-plugins-official"

# Image older than image/ in this checkout (pulled, not rebuilt): warn at task start and in plugin ls.
want="$(image_rev)"; ilab="$want"; clab="$want"; iname=agent-hub:base; running=true; pdirs="/opt/harness/plugins"
docker() {
  case "$1 $2" in
    "image inspect") echo "${ilab:-<no value>}" ;;
    "container inspect") echo "${clab:-<no value>}" ;;
    "inspect -f")
      case "$3" in *Config.Image*) echo "$iname" ;; *State.Running*) echo "$running" ;; *) echo "${clab:-<no value>}" ;; esac ;;
    "exec "*) [ -n "$pdirs" ] && printf '%s\n' $pdirs || return 126 ;;
  esac
}
check "image rev: tree of image/" yes "$(printf '%s' "$want" | grep -qE '^[0-9a-f]{40}$' && echo yes || echo no)"
check "stale: current image and container, no warning" "" "$(image_stale p1 2>&1)"
clab=old
check "stale: container predates the image" "proj up p1" "$(image_stale p1 2>&1 | grep -o 'proj up p1')"
ilab=""
check "stale: image built before labels" "run proj build" "$(image_stale p1 2>&1 | grep -o 'run proj build')"
ilab=old; clab=old
check "stale: image from an older image/" "run proj build" "$(image_stale p1 2>&1 | grep -o 'run proj build')"
iname=my/own:1
check "stale: user's own image not checked" "" "$(image_stale p1 2>&1)"
iname=agent-hub:base; ilab="$want"; clab="$want"
check "plugin ls: what really loads" "  loads: /opt/harness/plugins" "$(plugin_ls p1 2>&1 | grep loads)"
pdirs=""
check "plugin ls: old image cannot load" yes "$(plugin_ls p1 2>&1 | grep -q 'loads: nothing: this image cannot load' && echo yes || echo no)"
running=false
check "plugin ls: stopped container, settings only" 0 "$(plugin_ls p1 2>&1 | grep -c loads || true)"
unset -f docker

# Playwright browsers in the shared volume (proj idle): unused versions go, once a day, never during a task.
b="$(mktemp -d)"; mkdir -p "$b/chromium-1" "$b/chromium_headless_shell-2" "$b/.links" "$b/__dirlock"
touch -a -t 202001010000 "$b/.links/x"; echo x > "$b/chromium_headless_shell-2/chrome"
echo x > "$b/chromium-1/chrome"; echo x > "$b/chromium-1/data"; touch -a -t 202001010000 "$b/chromium-1/chrome" "$b/chromium-1/data"
check "browsers: the unused version is removed" "removed browser chromium-1 (unused for 30 days)" "$(sh -c "$BROWSERS_CLEAN_SH" sh "$b" 30)"
check "browsers: used ones and Playwright's own folders stay" ".links __dirlock chromium_headless_shell-2" "$(echo $(ls -A "$b" | LC_ALL=C sort))"
rm -rf "$b"
docker() { echo "$*" >> "$AGENT_HUB_HOME/browsers.log"; }
cleaned() { rm -f "$AGENT_HUB_HOME/browsers.log"; browsers_clean; grep -c "^run .*$BROWSERS_VOLUME" "$AGENT_HUB_HOME/browsers.log" 2>/dev/null || true; }
check "browsers: not while a task runs" 0 "$(running_tasks() { echo t; }; cleaned)"
check "browsers: BROWSER_DAYS=0 turns it off" "" "$(BROWSER_DAYS=0; cleaned)"
check "browsers: cleaned, then not again the same day" "1 " "$(cleaned) $(cleaned)"
unset -f docker cleaned

# Every named volume of the project file exists for old projects too: dc up creates what proj new did not.
check "compose: shared volumes are the ones proj creates" "agent-hub-browsers agent-hub-slots cargo-git cargo-registry" \
  "$(echo $(sed -nE 's/^  ([a-z-]+): \{ external: true \}$/\1/p' "$COMPOSE_FILE" | sort))"
check "mcp.json: the MCP browser is the image's, not the shared one" /ms-playwright "$(jq -r '.mcpServers.playwright.env.PLAYWRIGHT_BROWSERS_PATH' "$REPO_DIR/image/mcp.json")"

finish
