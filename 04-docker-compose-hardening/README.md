# Containerization & Compose Hardening (Docker + Compose)

Production container security runbook demonstrating how to package `devops-api` into a minimal multi-stage `node:22-alpine` image, drop root privileges (`uid 10001`), enforce a read-only root filesystem (`read_only: true` + `tmpfs`), strip all Linux kernel capabilities (`cap_drop: [ALL]`), restrict host port publishing to loopback (`127.0.0.1:8080`), and verify runtime health via a native Node.js `HEALTHCHECK`.

## Architecture & Defense-in-Depth Flow

```text
Host Loopback (127.0.0.1:8080) ──▶ Docker Bridge (backend_net) ──▶ devops-api-hardened (:8000 | uid 10001 | read_only | cap_drop: ALL)
```

## Design & Security Rationale

| Control / Choice | Problem Solved & Attack Surface Mitigated |
| :--- | :--- |
| **Multi-Stage `node:22-alpine` Build** | Separates dependency installation from the runtime image, reducing image footprint and stripping build tools from production. |
| **Non-Root Container User (`10001:10001`)** | Prevents container escape privilege escalation—compromised application processes execute as an unprivileged user rather than `uid 0` (`root`). |
| **`read_only: true` + `tmpfs: /tmp`** | Makes the container root filesystem immutable against malicious binary drops while providing a bounded 16 MB `noexec` in-memory `/tmp`. |
| **`cap_drop: [ALL]` + `no-new-privileges:true`** | Strips all Linux kernel capabilities (`NET_RAW`, `SYS_ADMIN`, etc.) and blocks `setuid`/`setgid` privilege escalation inside the container. |
| **Loopback Port Publish (`127.0.0.1:8080:8000`)** | Prevents Docker's `iptables` rules from bypassing UFW and exposing container ports directly on public network interfaces. |
| **Native Node.js `HEALTHCHECK`** | Uses Node's built-in `fetch` rather than installing `curl` or `wget`, keeping the runtime image minimal while detecting event-loop hangs. |

## Step 1: Stage Application Source & `.dockerignore`

```bash
mkdir -p 04-docker-compose-hardening/app
sudo cp -r /opt/devops-api/. 04-docker-compose-hardening/app/
sudo chown -R "$USER":"$USER" 04-docker-compose-hardening/app
cd 04-docker-compose-hardening

cat <<'EOF' > .dockerignore
.git
.env
*.md
node_modules
npm-debug.log
EOF
```

## Step 2: Create Multi-Stage Non-Root `Dockerfile`

```bash
cat <<'EOF' > Dockerfile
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

# Bind to all interfaces inside the isolated container network namespace
RUN sed -i 's/127\.0\.0\.1/0.0.0.0/g' /srv/app/server.js

USER 10001:10001
EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD node -e "fetch('[http://127.0.0.1:8000/healthz').then(r](http://127.0.0.1:8000/healthz').then(r) => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "server.js"]
EOF
```

## Step 3: Deploy Hardened `docker-compose.yml`

```bash
cat <<'EOF' > docker-compose.yml
services:
  devops-api:
    build:
      context: .
      dockerfile: Dockerfile
    image: devops-api:hardened-1.0
    container_name: devops-api-hardened
    restart: unless-stopped
    read_only: true
    tmpfs:
      - /tmp:size=16M,noexec,nosuid,nodev
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    ports:
      - "127.0.0.1:8080:8000"
    networks:
      - backend_net

networks:
  backend_net:
    driver: bridge
EOF

docker compose up -d --build
```

## Step 4: Audit Runtime Security & Health Status

```bash
docker ps --filter "name=devops-api-hardened"
docker exec devops-api-hardened id
docker exec devops-api-hardened touch /srv/app/test-write 2>&1 || true
ss -tulpn | grep 8080
curl -sS [http://127.0.0.1:8080/healthz](http://127.0.0.1:8080/healthz) | jq .
```

**Expected Output:**

```text
CONTAINER ID   IMAGE                     COMMAND                  CREATED              STATUS                        PORTS                      NAMES
5895929da1c9   devops-api:hardened-1.0   "docker-entrypoint.s…"   About a minute ago   Up About a minute (healthy)   127.0.0.1:8080->8000/tcp   devops-api-hardened
uid=10001(appuser) gid=10001(appgroup) groups=10001(appgroup)
touch: /srv/app/test-write: Read-only file system
tcp   LISTEN 0      4096            127.0.0.1:8080       0.0.0.0:*
{
  "status": "ok",
  "pid": 1
}
```
