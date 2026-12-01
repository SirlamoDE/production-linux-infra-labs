# Linux Service Deployment & Hardening Lab (`devops-api`)

A production-grade Linux DevOps reference documenting how to deploy a Node.js backend API under a dedicated non-login system account, manage process lifecycle and self-healing with `systemd`, sandbox the service using security drop-in overrides, and verify endpoints using `ss`, `curl`, and `jq`.

---

## Architecture & Security Overview

| Component | Path / Value | Purpose |
| :--- | :--- | :--- |
| **System User** | `appuser` (`uid=995`, `/usr/sbin/nologin`) | Least-privilege service account; blocks interactive SSH/shell login. |
| **App Directory** | `/opt/devops-api` (`appuser:appuser`) | Isolated application root outside `/home` and `/root`. |
| **System Runtime** | `/usr/local/bin/node` (`v22.21.1`) | Standalone Node binary accessible when `ProtectHome=true` blocks `~/.nvm`. |
| **Base Unit File** | `/etc/systemd/system/devops-api.service` | Boot startup, `Restart=always` supervision, and baseline filesystem isolation. |
| **Hardening Drop-In** | `/etc/systemd/system/devops-api.service.d/hardening.conf` | Kernel, device, capability, and syscall sandboxing (`8.3 EXPOSED` → `2.7 OK`). |


## Design & Security Rationale

| Control / Choice | Problem Solved & Attack Surface Mitigated |
| :--- | :--- |
| **`appuser` (`uid < 1000`, `/usr/sbin/nologin`)** | Eliminates root execution; prevents interactive SSH/TTY login and ensures compromised app code cannot modify system binaries or other users' files. |
| **`/usr/local/bin/node` vs `~/.nvm`** | `ProtectHome=true` isolates `/home` from the service namespace. Installing a standalone runtime under `/usr/local/bin` keeps `$PATH` deterministic across reboots without weakening home-directory isolation. |
| **`Restart=always` + `RestartSec=3`** | Guarantees automatic recovery from unhandled exceptions, OOM kills, or `SIGKILL` crashes while `RestartSec=3` prevents CPU thrashing during rapid failure loops. |
| **`systemd` Drop-In (`hardening.conf`)** | Keeps custom kernel/syscall restrictions (`CapabilityBoundingSet=`, `SystemCallFilter=@system-service`, `ProtectKernelTunables=true`) modular so upstream unit updates never overwrite security rules. |
| **`UMask=0077`** | Ensures any runtime logs, sockets, or temporary files created by the service default to owner-only permissions (`0600`/`0700`), preventing world-readable data leaks. |

---

## 1. Create the Dedicated Non-Root System User & Directory

Never run application services as `root` or as a personal developer user. Create a system account (`uid < 1000`) with no home directory and `/usr/sbin/nologin`, then transfer ownership of `/opt/devops-api`:

```bash
sudo useradd --system --no-create-home --shell /usr/sbin/nologin appuser
sudo mkdir -p /opt/devops-api
sudo chown -R appuser:appuser /opt/devops-api

### Verification
```bash
ls -ld /opt/devops-api
# Expected: drwxr-xr-x 2 appuser appuser 4096 ... /opt/devops-api
id appuser
# Expected: uid=995(appuser) gid=982(appuser) groups=982(appuser)
```
---
## Step 2: Install a System-Wide Node Binary (Bypassing nvm + ProtectHome=true)
 When Node.js is installed via nvm inside `/home/<user>/.nvm`, enabling `ProtectHome=true` in systemd makes `/home` inaccessible to the service and causes 203/EXEC (Permission denied). Copying the standalone node binary into `/usr/local/bin/node` solves this cleanly without altering your personal nvm `$PATH`:

```bash
sudo install -m 0755 /home/mesh/.nvm/versions/node/v22.21.1/bin/node /usr/local/bin/node

### Verification
```bash
which node && /usr/local/bin/node -v
# Expected:
# /home/mesh/.nvm/versions/node/v22.21.1/bin/node (interactive user still uses nvm)
# v22.21.1 (systemd uses /usr/local/bin/node)
```



## Step 3: Node.js API Application (`/opt/devops-api/server.js`)
Create the application file as appuser using sudo -u appuser tee (so shell redirection writes with appuser ownership). The server binds to 0.0.0.0:8000 and logs structured timestamps and PIDs to stdout for journalctl:

```bash
sudo -u appuser tee /opt/devops-api/server.js > /dev/null <<'EOF'
const http = require("node:http");

const PORT = Number(process.env.PORT || 8000);
const HOST = "0.0.0.0";

const server = http.createServer((req, res) => {
  console.log(`${new Date().toISOString()} ${req.method} ${req.url} pid=${process.pid}`);
  if (req.url === "/healthz") {
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ status: "ok", pid: process.pid }));
    return;
  }
  res.writeHead(200, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ service: "devops-api", message: "Running under systemd" }));
});

server.listen(PORT, HOST, () => {
  console.log(`devops-api listening on http://${HOST}:${PORT} (pid=${process.pid})`);
});
EOF
```
#### Endpoints:

GET /healthz → {"status":"ok","pid":<PID>}

GET /* → {"service":"devops-api","message":"Running under systemd"}

### Syntax Verification
```bash
sudo -u appuser node --check /opt/devops-api/server.js
```

---

## Step 4: Configure the `systemd` Service & Self-Healing (Restart=always)

Create `/etc/systemd/system/devops-api.service`:

```bash
sudo tee /etc/systemd/system/devops-api.service > /dev/null <<'EOF'
[Unit]
Description=DevOps Lab Node.js API Service
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=appuser
Group=appuser
WorkingDirectory=/opt/devops-api
Environment=PORT=8000
ExecStart=/usr/local/bin/node /opt/devops-api/server.js
Restart=always
RestartSec=3

# Baseline Filesystem & Privilege Isolation
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
```

Reload the `systemd` daemon, enable the service to start on boot, and start it immediately:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now devops-api.service
sudo systemctl status devops-api.service --no-pager
```

### Verify Active Socket & HTTP Endpoint
```bash
ss -tulpn | grep 8000
curl -i http://127.0.0.1:8000/healthz
curl -sS http://127.0.0.1:8000/healthz | jq .
```

### Self-Healing Crash Test (`SIGKILL`)
Simulate an unexpected process crash (`SIGKILL`) and confirm `systemd` automatically recovers the service with a new PID:

```bash
PID=$(systemctl show --property MainPID --value devops-api.service)
sudo kill -9 "$PID" && sleep 4
sudo systemctl status devops-api.service --no-pager
journalctl -u devops-api.service -n 8 --no-pager
```

<details>
<summary><strong>Expected Output</strong> (click to expand)</summary>

```text
systemd[1]: devops-api.service: Main process exited, code=killed, status=9/KILL
systemd[1]: devops-api.service: Failed with result 'signal'.
systemd[1]: devops-api.service: Scheduled restart job, restart counter is at 1.
systemd[1]: Started devops-api.service - DevOps Lab Node.js API Service.
node[15088]: devops-api listening on [http://0.0.0.0:8000](http://0.0.0.0:8000) (pid=15088)
```
</details>


---

## Step 5: Security Hardening (`systemd` Drop-In Override)
#### Audit baseline service exposure:
Auditing the baseline unit with systemd-analyze security devops-api.service reported 8.3 EXPOSED. Instead of editing the main .service file directly, create a drop-in override in /etc/systemd/system/devops-api.service.d/hardening.conf:

```bash
systemd-analyze security devops-api.service | tail -n 12
# Baseline result: 8.3 EXPOSED
```

Apply a drop-in configuration at `/etc/systemd/system/devops-api.service.d/hardening.conf` to restrict capabilities, system calls, kernel access, and default file permissions (`UMask=0077`):

```bash
sudo mkdir -p /etc/systemd/system/devops-api.service.d
sudo tee /etc/systemd/system/devops-api.service.d/hardening.conf > /dev/null <<'EOF'
[Service]
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectKernelLogs=true
ProtectControlGroups=true
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
PrivateDevices=true
CapabilityBoundingSet=
SystemCallArchitectures=native
SystemCallFilter=@system-service
SystemCallFilter=~@privileged @resources
UMask=0077
EOF

sudo systemctl daemon-reload
sudo systemctl restart devops-api.service
```

### Post-Hardening Verification
```bash
systemd-analyze security devops-api.service | tail -n 5
# Hardened result: 2.7 OK

curl -sS http://127.0.0.1:8000/healthz | jq .
```

---

## Operational Cheat Sheet

| Action | Command |
| :--- | :--- |
| **Check service status** | `sudo systemctl status devops-api.service --no-pager` |
| **Restart service after edits** | `sudo systemctl restart devops-api.service` |
| **Stream live application logs** | `sudo journalctl -u devops-api.service -f` |
| **Verify listening TCP port** | `ss -tulpn \| grep 8000` |
| **Query & format `/healthz`** | `curl -sS http://127.0.0.1:8000/healthz \| jq .` |
| **Run security exposure audit** | `systemd-analyze security devops-api.service` |
