#!/usr/bin/env bash
# One-time droplet prep. Run as root on a fresh DigitalOcean droplet created
# from the Docker marketplace image:
#
#   ./bootstrap.sh
#
# Safe to re-run -- every step checks before acting.
set -euo pipefail

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }

[[ $EUID -eq 0 ]] || { echo "Run this as root (you are $(whoami))."; exit 1; }

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log "Checking Docker"
if ! command -v docker >/dev/null 2>&1; then
  echo "Docker not found. Either recreate the droplet from DigitalOcean's"
  echo "Docker marketplace image, or run: curl -fsSL https://get.docker.com | sh"
  exit 1
fi
docker compose version >/dev/null 2>&1 || { echo "The docker compose plugin is missing."; exit 1; }
docker --version

# A 2 GB droplet will OOM during the npm install without this. Swap is slow, but
# slow beats a build that dies two thirds of the way through.
log "Configuring swap"
if swapon --show | grep -q '/swapfile'; then
  echo "swapfile already active, skipping"
else
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  echo "2G swapfile created and made persistent"
fi
# Prefer RAM, but don't let the kernel OOM-kill an agent when swap is available.
sysctl -q -w vm.swappiness=10
grep -q '^vm.swappiness' /etc/sysctl.conf || echo 'vm.swappiness=10' >> /etc/sysctl.conf

log "Configuring firewall"
# Order matters: allow SSH BEFORE enabling, or you lock yourself out.
ufw allow OpenSSH >/dev/null
ufw allow 80/tcp   >/dev/null
ufw allow 443/tcp  >/dev/null
ufw allow 443/udp  >/dev/null   # HTTP/3
ufw --force enable >/dev/null
ufw status verbose
# Note: Docker writes its own iptables rules and bypasses ufw for published
# ports. That is fine here -- only Caddy publishes anything, and only 80/443.
# The Paseo daemon has no `ports:` entry, so it is unreachable from outside.

log "Enabling automatic security updates"
if ! dpkg -l unattended-upgrades >/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades
fi
dpkg-reconfigure -f noninteractive unattended-upgrades

log "Checking .env"
if [[ ! -f "$REPO_DIR/.env" ]]; then
  cp "$REPO_DIR/.env.example" "$REPO_DIR/.env"
  chmod 600 "$REPO_DIR/.env"
  warn "Created .env from the example. Edit it, then re-run this script:"
  warn "  - DATA_DIR    your volume mount, or . for the droplet disk"
  warn "  - PASEO_HOSTNAME  your real domain"
  warn "  - PASEO_PASSWORD  openssl rand -base64 24"
else
  chmod 600 "$REPO_DIR/.env"
  missing=0
  for key in PASEO_HOSTNAME ACME_EMAIL PASEO_PASSWORD; do
    if ! grep -qE "^${key}=.+" "$REPO_DIR/.env"; then
      warn "$key is empty or missing in .env"
      missing=1
    fi
  done
  [[ $missing -eq 0 ]] && echo ".env looks complete"
fi

log "Creating data directories"
# shellcheck disable=SC1091
DATA_DIR="$(grep -E '^DATA_DIR=' "$REPO_DIR/.env" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"'"'"' ')"
DATA_DIR="${DATA_DIR:-.}"
[[ "$DATA_DIR" == "." ]] && DATA_DIR="$REPO_DIR"

if [[ "$DATA_DIR" != "$REPO_DIR" ]]; then
  if [[ ! -d "$DATA_DIR" ]]; then
    warn "DATA_DIR=$DATA_DIR does not exist."
    warn "If you attached a Block Storage volume, check the mount name:  lsblk"
    warn "Fix DATA_DIR in .env and re-run. Not creating it -- a plain directory"
    warn "here would silently put all your data on the droplet disk instead."
    exit 1
  fi
  if command -v mountpoint >/dev/null 2>&1 && ! mountpoint -q "$DATA_DIR"; then
    warn "$DATA_DIR exists but is NOT a mount point."
    warn "Your volume is probably not mounted -- data would land on the droplet"
    warn "disk. Check 'lsblk' and /etc/fstab, or set DATA_DIR=. deliberately."
  fi
fi

# The container's daemon runs as uid/gid 1000. These must be writable by it or
# every agent action fails with EACCES.
mkdir -p "$DATA_DIR/paseo-home" "$DATA_DIR/workspace"
chown -R 1000:1000 "$DATA_DIR/paseo-home" "$DATA_DIR/workspace"
ls -ld "$DATA_DIR/paseo-home" "$DATA_DIR/workspace"
echo
echo "Space available to agents:"
df -h "$DATA_DIR" | tail -2

log "Done"
cat <<'EOF'
Next:
  1. Point a DNS A record at this droplet's public IP and wait for it to resolve.
  2. Make sure .env is filled in.
  3. docker compose up -d --build     (first build takes ~5-10 min on 1 vCPU)
  4. docker compose logs -f caddy     (watch the cert get issued)
EOF
