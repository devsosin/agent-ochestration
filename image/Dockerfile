# syntax=docker/dockerfile:1
# Agent images. Build with `bin/proj build` (tags agent-hub:base, web, rust, rust-web); bin/proj picks one per project
# from its code (Cargo.toml → rust, package.json → web, both → rust-web).
#   base      Claude Code, Codex CLI, gh, git, Docker CLI (marketing and plain repos)
#   web       base + Playwright MCP, Chromium, Korean fonts (frontend)
#   rust      base + Rust toolchain with rust-analyzer
#   rust-web  rust + the web layer (Rust backend and frontend in one workspace)

FROM node:22-bookworm-slim AS base
ARG CLAUDE_CODE_VERSION=latest
ARG CODEX_VERSION=latest

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git jq python3 ripgrep less procps openssh-client bubblewrap \
 && install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list \
 # Docker CLI + compose; they reach the host only through the project's proxy (DOCKER_HOST=tcp://docker:2375).
 && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo $VERSION_CODENAME) stable" \
      > /etc/apt/sources.list.d/docker.list \
 && apt-get update && apt-get install -y --no-install-recommends gh docker-ce-cli docker-compose-plugin \
 && rm -rf /var/lib/apt/lists/*

RUN npm install -g @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION} && npm cache clean --force
# Helper CLI that agents call headless through ask-codex. Its login is per account on the host (proj helper: Codex
# accounts), bind-mounted at ~/.codex; nothing is baked in.
RUN npm install -g @openai/codex@${CODEX_VERSION} && npm cache clean --force

# Fallback only: compose mounts each project's own file here (proj plugin), which bin/proj starts from this one.
COPY managed-settings.json /etc/claude-code/managed-settings.json
COPY gitconfig /etc/gitconfig
COPY profile.sh /etc/profile.d/agent-hub.sh
COPY agent-run /usr/local/bin/agent-run
COPY plugin-dirs /usr/local/lib/agent-hub/plugin-dirs
COPY install-web /usr/local/lib/agent-hub/install-web
COPY ask-codex agent-usage heavy relay /usr/local/bin/
# Builds and tests of all projects take turns (heavy): shims/ comes first on PATH and queues pnpm and, in Rust images, cargo.
COPY shim /usr/local/lib/agent-hub/shim
# Codex system config: managed guard hook (hooks/cli-guard); user and project hooks are ignored. Root-owned, not
# writable by the agent (COPY keeps the checkout's file mode).
COPY codex-requirements.toml /etc/codex/requirements.toml
RUN chown -R root:root /etc/codex && chmod 755 /etc/codex && chmod 644 /etc/codex/requirements.toml
# Hooks the settings profiles point at (image/settings/common.json).
COPY hooks/ /usr/local/lib/agent-hub/hooks/
RUN chmod 755 /usr/local/bin/agent-run /usr/local/bin/ask-codex /usr/local/bin/agent-usage /usr/local/bin/heavy /usr/local/bin/relay /usr/local/lib/agent-hub/shim /usr/local/lib/agent-hub/plugin-dirs /usr/local/lib/agent-hub/install-web /usr/local/lib/agent-hub/hooks/* \
 && install -d /usr/local/lib/agent-hub/shims && ln -s ../shim /usr/local/lib/agent-hub/shims/pnpm \
 && echo '. /etc/profile.d/agent-hub.sh' >> /etc/bash.bashrc \
 # Mount points owned by node so named volumes copy that ownership on first mount.
 && install -d -o node -g node /home/node/.claude /home/node/.codex /usr/local/cargo/registry /usr/local/cargo/git /var/agent-hub/tasks /var/agent-hub/slots /var/agent-hub/browsers

# Updates come from rebuilding the image, not from inside a running container.
ENV PATH=/usr/local/lib/agent-hub/shims:$PATH \
    DISABLE_AUTOUPDATER=1 \
    TZ=Asia/Seoul \
    CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1 \
    CLAUDE_CONFIG_DIR=/home/node/.claude

USER node
WORKDIR /home/node
CMD ["sleep", "infinity"]


FROM base AS web
ARG PLAYWRIGHT_MCP_VERSION=latest
USER root
RUN /usr/local/lib/agent-hub/install-web "$PLAYWRIGHT_MCP_VERSION"
COPY mcp.json /etc/agent-hub/mcp.json
RUN chmod 644 /etc/agent-hub/mcp.json
# For the repos: a volume of all projects (compose), so each Playwright version downloads its browser once. Playwright must not
# clean it up: it would delete the browsers of projects whose paths this container does not have (proj idle does it).
ENV PLAYWRIGHT_BROWSERS_PATH=/var/agent-hub/browsers PLAYWRIGHT_SKIP_BROWSER_GC=1
USER node


# Compiled apart from base, so that a new Claude Code version does not compile it again. Same Debian as base.
# The version and features are the ones of harness docs/rust/templates/verify.sh, which installs it when it is missing.
FROM rust:1-slim-bookworm AS sqlx-cli
ARG SQLX_CLI_VERSION=0.9.0
RUN cargo install sqlx-cli --version "$SQLX_CLI_VERSION" --locked --no-default-features --features postgres,rustls --root /out


FROM base AS rust
USER root
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/lib/agent-hub/shims:/usr/local/cargo/bin:$PATH
# rust-analyzer: Claude Code's LSP (plugin rust-analyzer-lsp@claude-plugins-official, which bin/proj turns on).
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential pkg-config libssl-dev \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --component rustfmt,clippy,rust-analyzer --no-modify-path \
 && chown -R node:node /usr/local/cargo /usr/local/rustup \
 && ln -s ../shim /usr/local/lib/agent-hub/shims/cargo
COPY --from=sqlx-cli --chown=node:node /out/bin/ /usr/local/cargo/bin/
USER node


FROM rust AS rust-web
ARG PLAYWRIGHT_MCP_VERSION=latest
USER root
RUN /usr/local/lib/agent-hub/install-web "$PLAYWRIGHT_MCP_VERSION"
COPY mcp.json /etc/agent-hub/mcp.json
RUN chmod 644 /etc/agent-hub/mcp.json
ENV PLAYWRIGHT_BROWSERS_PATH=/var/agent-hub/browsers PLAYWRIGHT_SKIP_BROWSER_GC=1
USER node
