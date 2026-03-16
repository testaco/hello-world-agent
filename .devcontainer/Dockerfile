FROM node:20

ARG TZ
ENV TZ="$TZ"

ARG CLAUDE_CODE_VERSION=latest

# System packages
RUN apt-get update && apt-get install -y --no-install-recommends \
  git curl jq sudo fzf zsh python3 \
  iptables ipset iproute2 dnsutils aggregate \
  nano vim less procps unzip gnupg2 gh \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

ENV DEVCONTAINER=true

# Directories and permissions
RUN mkdir -p /workspace /home/node/.claude /usr/local/share/npm-global /commandhistory && \
  chown -R node:node /workspace /home/node/.claude /usr/local/share/npm-global /commandhistory

# Allow node to run firewall
RUN echo "node ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh" \
  > /etc/sudoers.d/node && chmod 0440 /etc/sudoers.d/node

ENV NPM_CONFIG_PREFIX=/usr/local/share/npm-global
ENV PATH=$PATH:/usr/local/share/npm-global/bin

# Install harness as node (npm drops privileges)
USER node
RUN npm install -g @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}

# Persist bash history
RUN touch /commandhistory/.bash_history

# Firewall (as root)
USER root
COPY init-firewall.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/init-firewall.sh
USER node

WORKDIR /workspace
