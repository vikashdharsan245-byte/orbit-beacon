# syntax=docker/dockerfile:1.7

FROM node:22.11.0-alpine3.20 AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

FROM node:22.11.0-alpine3.20 AS runtime
ENV NODE_ENV=production \
    HEARTBEAT_FILE=/tmp/worker-heartbeat \
    HEARTBEAT_INTERVAL_MS=5000
WORKDIR /app

COPY --from=deps --chown=node:node /app/node_modules ./node_modules
COPY --chown=node:node package.json ./
COPY --chown=node:node src ./src

USER node

# Heartbeat-based healthcheck: fails if the worker loop has not updated the heartbeat recently.
HEALTHCHECK --interval=15s --timeout=5s --start-period=20s --retries=5 \
  CMD node -e "const fs=require('fs');const f=process.env.HEARTBEAT_FILE||'/tmp/worker-heartbeat';const s=fs.statSync(f);const maxAgeMs=30000;if(Date.now()-s.mtimeMs>maxAgeMs)process.exit(1);process.exit(0)"

CMD ["node", "src/index.js"]
