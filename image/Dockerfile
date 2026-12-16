# syntax=docker/dockerfile:1
# Agent images. Build with `bin/proj build` (tags agent-hub:base, web, rust, rust-web); bin/proj picks one per project
# from its code (Cargo.toml → rust, package.json → web, both → rust-web).
#   base      Claude Code, Gemini CLI, Codex CLI, gh, git, Docker CLI (marketing and plain repos)
#   web       base + Playwright MCP, Chromium, Korean fonts (frontend)
#   rust      base + Rust toolchain with rust-analyzer
#   rust-web  rust + the web layer (Rust backend and frontend in one workspace)

FROM node:22-bookworm-slim AS base
ARG CLAUDE_CODE_VERSION=latest
ARG GEMINI_CLI_VERSION=latest
ARG CODEX_VERSION=latest
ARG NANOBANANA_REF=5badc5aafea8751fe059a054b629cf2d989bceb1

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git jq ripgrep less procps openssh-client bubblewrap \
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
# Helper CLIs that agents call headless through ask-gemini / ask-codex. Their logins are per account on the host
# (proj helper: Codex / Gemini accounts), bind-mounted at ~/.gemini and ~/.codex; nothing is baked in.
RUN npm install -g @google/gemini-cli@${GEMINI_CLI_VERSION} @openai/codex@${CODEX_VERSION} && npm cache clean --force
# NanoBanana (Gemini image MCP), pinned and root-owned: Gemini skips system MCP servers in writable folders. Its API key
# comes from the nanobanana_key secret through ask-gemini only.
RUN git clone -q https://github.com/gemini-cli-extensions/nanobanana /opt/nanobanana \
 && git -C /opt/nanobanana checkout -q "$NANOBANANA_REF" && rm -rf /opt/nanobanana/.git \
 && cd /opt/nanobanana/mcp-server && npm ci --no-audit --no-fund && npm run build && npm prune --omit=dev \
 && npm cache clean --force

# Fallback only: compose mounts each project's own file here (proj plugin), which bin/proj starts from this one.
COPY managed-settings.json /etc/claude-code/managed-settings.json
COPY gitconfig /etc/gitconfig
COPY profile.sh /etc/profile.d/agent-hub.sh
COPY agent-run /usr/local/bin/agent-run
COPY plugin-dirs /usr/local/lib/agent-hub/plugin-dirs
COPY install-web /usr/local/lib/agent-hub/install-web
COPY mcp.json /etc/agent-hub/mcp.json
COPY ask-gemini ask-codex agent-usage /usr/local/bin/
COPY gemini-policy.toml gemini-image-policy.toml /etc/agent-hub/
# System settings (root-owned: Gemini skips settings in writable dirs): Google login, no self-update, the guard hook
# (hooks/cli-guard), NanoBanana MCP. Codex: managed guard hook; user and project hooks are ignored.
COPY gemini-settings.json /etc/gemini-cli/settings.json
COPY codex-requirements.toml /etc/codex/requirements.toml
# COPY keeps the checkout's file mode: a group-writable checkout (umask 002) would make Gemini skip its system settings
# without a word (Google login, guard hook, NanoBanana gone; it then asks for an API key). Set the modes it requires.
RUN chown -R root:root /etc/gemini-cli /etc/codex /etc/agent-hub \
 && chmod 755 /etc/gemini-cli /etc/codex /etc/agent-hub && chmod 644 /etc/gemini-cli/settings.json /etc/codex/requirements.toml /etc/agent-hub/*
# Hooks the settings profiles point at (image/settings/common.json).
COPY hooks/ /usr/local/lib/agent-hub/hooks/
RUN chmod 755 /usr/local/bin/agent-run /usr/local/bin/ask-gemini /usr/local/bin/ask-codex /usr/local/bin/agent-usage /usr/local/lib/agent-hub/plugin-dirs /usr/local/lib/agent-hub/install-web /usr/local/lib/agent-hub/hooks/* \
 && echo '. /etc/profile.d/agent-hub.sh' >> /etc/bash.bashrc \
 # Mount points owned by node so named volumes copy that ownership on first mount.
 && install -d -o node -g node /home/node/.claude /home/node/.gemini /home/node/.codex /usr/local/cargo/registry /usr/local/cargo/git /var/agent-hub/tasks

# Updates come from rebuilding the image, not from inside a running container.
ENV DISABLE_AUTOUPDATER=1 \
    TZ=Asia/Seoul \
    CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1 \
    CLAUDE_CONFIG_DIR=/home/node/.claude \
    # Gemini keeps its Google login in ~/.gemini/oauth_creds.json (the mounted account folder), not a keyring.
    GEMINI_FORCE_FILE_STORAGE=true

USER node
WORKDIR /home/node
CMD ["sleep", "infinity"]


FROM base AS web
ARG PLAYWRIGHT_MCP_VERSION=latest
USER root
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
RUN /usr/local/lib/agent-hub/install-web "$PLAYWRIGHT_MCP_VERSION"
COPY mcp-web.json /etc/agent-hub/mcp.json
USER node


FROM base AS rust
USER root
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH
# rust-analyzer: Claude Code's LSP (plugin rust-analyzer-lsp@claude-plugins-official, which bin/proj turns on).
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential pkg-config libssl-dev \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal --component rustfmt,clippy,rust-analyzer --no-modify-path \
 && chown -R node:node /usr/local/cargo /usr/local/rustup
USER node


FROM rust AS rust-web
ARG PLAYWRIGHT_MCP_VERSION=latest
USER root
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
RUN /usr/local/lib/agent-hub/install-web "$PLAYWRIGHT_MCP_VERSION"
COPY mcp-web.json /etc/agent-hub/mcp.json
USER node
