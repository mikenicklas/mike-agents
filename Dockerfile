# syntax=docker/dockerfile:1

# The official image is built on node:22-bookworm and already ships bash,
# ca-certificates, curl, git, gosu, openssh-client, procps and tini. It also
# already sets PASEO_WEB_UI_ENABLED=true, PASEO_LISTEN=0.0.0.0:6767, and points
# CLAUDE_CONFIG_DIR / CODEX_HOME / the XDG dirs under /home/paseo -- which is why
# the single /home/paseo volume is enough to persist every agent's login.
FROM ghcr.io/getpaseo/paseo:latest

# The image's entrypoint intentionally starts as root so it can fix ownership on
# mounted dirs, then drops to the `paseo` user with gosu. Do NOT add a `USER
# paseo` line at the end of this file or that fixup is skipped.
USER root

# gh comes from GitHub's own apt repo; the keyring is a plain file so this works
# without gnupg installed.
RUN set -eux; \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      -o /usr/share/keyrings/githubcli-archive-keyring.gpg; \
    chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg; \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
      > /etc/apt/sources.list.d/github-cli.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      gh \
      ripgrep \
      fd-find \
      jq \
      less \
      unzip \
      zip \
      rsync \
      tmux \
      ca-certificates \
      python3 \
      python3-venv \
      build-essential; \
    ln -sf "$(command -v fdfind)" /usr/local/bin/fd; \
    rm -rf /var/lib/apt/lists/*

# The agent CLIs. Installed globally as root; they run as the `paseo` user and
# cannot self-update from there, which is deliberate -- upgrading an agent means
# rebuilding this image (see README: "Updating"), so a rebuild is reproducible.
RUN set -eux; \
    npm install -g \
      @anthropic-ai/claude-code \
      @openai/codex \
      opencode-ai; \
    npm cache clean --force

# Smoke-test that each CLI actually resolves, so a broken build fails here rather
# than silently at 11pm when you try to start a session from your phone.
RUN set -eux; \
    claude --version; \
    codex --version; \
    opencode --version
