#!/usr/bin/env bash
set -euo pipefail

# Provision initial Let's Encrypt TLS certificate and render Nginx production config.
# Usage:
#   DOMAIN=beacon.example.com CERTBOT_EMAIL=you@example.com ./scripts/init-letsencrypt.sh

DOMAIN="${DOMAIN:?DOMAIN is required (e.g. beacon.example.com)}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:?CERTBOT_EMAIL is required}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

mkdir -p /var/www/certbot /etc/letsencrypt

echo "Rendering nginx/default.prod.conf for ${DOMAIN}..."
sed "s/\${DOMAIN}/${DOMAIN}/g" nginx/default.prod.conf.template > nginx/default.prod.conf

echo "Requesting Let's Encrypt certificate for ${DOMAIN}..."
docker run --rm \
  -v /etc/letsencrypt:/etc/letsencrypt \
  -v /var/www/certbot:/var/www/certbot \
  certbot/certbot:v2.11.0 certonly \
  --webroot -w /var/www/certbot \
  -d "${DOMAIN}" \
  --email "${CERTBOT_EMAIL}" \
  --agree-tos \
  --non-interactive

echo "Reloading nginx with TLS certificate..."
docker compose -f docker-compose.prod.yml exec -T nginx nginx -t
docker compose -f docker-compose.prod.yml exec -T nginx nginx -s reload

echo "Certificate provisioned. Add a cron job for automatic renewal:"
echo "0 3 * * * docker run --rm -v /etc/letsencrypt:/etc/letsencrypt -v /var/www/certbot:/var/www/certbot certbot/certbot:v2.11.0 renew --quiet && cd ${ROOT_DIR} && docker compose -f docker-compose.prod.yml exec -T nginx nginx -s reload"
