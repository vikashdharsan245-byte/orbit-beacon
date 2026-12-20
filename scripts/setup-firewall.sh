#!/usr/bin/env bash
set -euo pipefail

# Configure UFW host firewall on the production Linux VM.
# Exposes only SSH (22), HTTP (80), and HTTPS (443).
# Postgres (5432), Redis (6379), API (3000), and Frontend (8080) remain closed.

SSH_CIDR="${SSH_CIDR:-any}"

if ! command -v ufw >/dev/null 2>&1; then
  echo "ERROR: ufw is not installed. Install with: sudo apt-get install -y ufw" >&2
  exit 1
fi

sudo ufw --force reset
sudo ufw default deny incoming
sudo ufw default allow outgoing

if [ "$SSH_CIDR" = "any" ]; then
  sudo ufw allow 22/tcp comment 'SSH'
else
  sudo ufw allow from "$SSH_CIDR" to any port 22 proto tcp comment 'Restricted SSH'
fi

sudo ufw allow 80/tcp comment 'HTTP (ACME + redirect)'
sudo ufw allow 443/tcp comment 'HTTPS (Nginx)'

sudo ufw --force enable
sudo ufw status verbose
