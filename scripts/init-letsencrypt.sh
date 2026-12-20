#!/usr/bin/env bash
set -euo pipefail

# Bootstrap Let's Encrypt TLS certificates for Orbit Beacon and configure renewal.
# Usage:
#   DOMAIN=beacon.example.com CERTBOT_EMAIL=you@example.com IMAGE_TAG=<sha> ./scripts/init-letsencrypt.sh

DOMAIN="${DOMAIN:?DOMAIN is required (e.g. beacon.example.com)}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:?CERTBOT_EMAIL is required}"
IMAGE_TAG="${IMAGE_TAG:-$(cat .deploy-state/current-tag 2>/dev/null || true)}"
if [ -z "$IMAGE_TAG" ]; then
  echo "ERROR: IMAGE_TAG (commit SHA) is required to start Nginx if not already running." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

mkdir -p /var/www/certbot /etc/letsencrypt

# Step 1: Write temporary HTTP-only config so Nginx can start and serve ACME challenges
# before the TLS certificate files exist.
cat > nginx/default.prod.conf <<EOF
server {
    listen 8080;
    server_name ${DOMAIN};

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location = /nginx-health {
        access_log off;
        default_type application/json;
        return 200 '{"status":"ok"}';
    }

    location / {
        proxy_pass http://frontend_upstream;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header Connection "";
    }
}
EOF

# Ensure Compose tag variables are populated (no :latest fallback)
export BLUE_TAG="${BLUE_TAG:-$IMAGE_TAG}"
export GREEN_TAG="${GREEN_TAG:-$IMAGE_TAG}"
export WORKER_TAG="${WORKER_TAG:-$IMAGE_TAG}"
export NGINX_TAG="${NGINX_TAG:-$IMAGE_TAG}"

if ! docker compose -f docker-compose.prod.yml ps -q nginx | grep -q .; then
  echo "Starting Nginx with temporary HTTP-only ACME config..."
  docker compose -f docker-compose.prod.yml up -d nginx
else
  docker compose -f docker-compose.prod.yml exec -T nginx nginx -t
  docker compose -f docker-compose.prod.yml exec -T nginx nginx -s reload
fi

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

# Step 2: Allow the non-root nginx user (UID/GID 101 in nginx:1.27.3-alpine) to read certs
# without making private keys world-readable.
echo "Setting read permissions for non-root nginx container (GID 101)..."
chgrp -R 101 /etc/letsencrypt/live /etc/letsencrypt/archive
chmod 750 /etc/letsencrypt/live /etc/letsencrypt/archive
find /etc/letsencrypt/live /etc/letsencrypt/archive -type d -exec chmod 750 {} +
find /etc/letsencrypt/live /etc/letsencrypt/archive -type f -name 'privkey*.pem' -exec chmod 640 {} +
find /etc/letsencrypt/live /etc/letsencrypt/archive -type f ! -name 'privkey*.pem' -exec chmod 644 {} +

# Step 3: Render full HTTPS Nginx config and reload
echo "Rendering HTTPS nginx/default.prod.conf for ${DOMAIN}..."
sed "s/\${DOMAIN}/${DOMAIN}/g" nginx/default.prod.conf.template > nginx/default.prod.conf

docker compose -f docker-compose.prod.yml exec -T nginx nginx -t
docker compose -f docker-compose.prod.yml exec -T nginx nginx -s reload

echo "Certificate provisioned and HTTPS enabled."
echo "Add this root cron job for automatic renewal (preserves GID 101 permissions and reloads Nginx):"
echo "0 3 * * * docker run --rm -v /etc/letsencrypt:/etc/letsencrypt -v /var/www/certbot:/var/www/certbot certbot/certbot:v2.11.0 renew --quiet --deploy-hook \"chgrp -R 101 /etc/letsencrypt/live /etc/letsencrypt/archive && chmod -R g+rX /etc/letsencrypt/live /etc/letsencrypt/archive\" && cd ${ROOT_DIR} && docker compose -f docker-compose.prod.yml exec -T nginx nginx -s reload"
