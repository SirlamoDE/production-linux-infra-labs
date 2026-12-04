# Stage 1: Dependency & artifact staging
FROM node:22-alpine AS builder
WORKDIR /build
COPY app/ ./
RUN if [ -f package-lock.json ]; then npm ci --omit=dev; \
    elif [ -f package.json ]; then npm install --omit=dev; fi

# Stage 2: Minimal non-root production runtime
FROM node:22-alpine AS runtime
ENV NODE_ENV=production
WORKDIR /srv/app

RUN addgroup -g 10001 -S appgroup && \
    adduser -u 10001 -S appuser -G appgroup

COPY --from=builder --chown=10001:10001 /build /srv/app

# Ensure app binds to 0.0.0.0 inside the isolated container namespace
RUN sed -i 's/127\.0\.0\.1/0.0.0.0/g' /srv/app/server.js

USER 10001:10001
EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:8000/healthz').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "server.js"]
