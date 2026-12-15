# syntax=docker/dockerfile:1.7

FROM node:22.11.0-alpine3.20 AS build
WORKDIR /app
COPY package.json build.js ./
COPY src ./src
ARG API_BASE_URL=/api
ENV API_BASE_URL=${API_BASE_URL}
RUN npm run build

FROM node:22.11.0-alpine3.20 AS runtime
ENV NODE_ENV=production
WORKDIR /app

COPY --chown=node:node package.json serve.js safe-path.js ./
COPY --from=build --chown=node:node /app/dist ./dist

USER node
EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=5s --start-period=15s --retries=5 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||8080)+'/healthz').then(r=>process.exit(r.status===200?0:1)).catch(()=>process.exit(1))"

CMD ["node", "serve.js"]
