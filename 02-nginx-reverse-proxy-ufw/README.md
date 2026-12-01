# Reverse Proxy & Host Perimeter Firewall (`Nginx` + `UFW`)

Production ingress hardening runbook demonstrating how to isolate an internal Node.js API (`devops-api`) on the loopback interface (`127.0.0.1:8000`), terminate public HTTP traffic on port `80` with **Nginx**, and enforce a default-deny host firewall using **UFW**.

---

## Architecture & Traffic Flow

```text
Client ──▶ UFW (Default Deny; Allow 80/tcp) ──▶ Nginx (:80) ──▶ devops-api (127.0.0.1:8000)
```

---

## Design & Security Rationale

| Control / Choice | Problem Solved & Attack Surface Mitigated |
| :--- | :--- |
| **Loopback-Only Bind (`127.0.0.1:8000`)** | Removes the Node.js application socket from external network interfaces (`eth0`/`wlan0`), preventing direct bypass of reverse-proxy timeouts and headers. |
| **Nginx Reverse Proxy (`:80`)** | Buffers slow client connections, injects `X-Real-IP` and `X-Forwarded-For` headers, and decouples external ingress ports from internal application ports. |
| **UFW Default-Deny Policy** | Drops all unsolicited inbound packets at the netfilter kernel layer except explicitly allowlisted ingress services (`80/tcp`). |

---

## Step 1: Restrict `devops-api` to Loopback (`127.0.0.1`)

```bash
sudo -u appuser sed -i 's/const HOST = "0.0.0.0";/const HOST = "127.0.0.1";/' /opt/devops-api/server.js
sudo systemctl restart devops-api.service
ss -tulpn | grep 8000
```

**Expected Output:**

```text
tcp   LISTEN 0      511        127.0.0.1:8000       0.0.0.0:*
```

---

## Step 2: Configure Nginx Reverse Proxy on Port 80

```bash
sudo apt install -y nginx
sudo systemctl enable --now nginx

sudo tee /etc/nginx/sites-available/devops-api > /dev/null <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name _;

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 30s;
    }
}
NGINX

sudo rm -f /etc/nginx/sites-enabled/default
sudo ln -sf /etc/nginx/sites-available/devops-api /etc/nginx/sites-enabled/devops-api
sudo nginx -t && sudo systemctl reload nginx
curl -sS http://127.0.0.1/healthz | jq .
```

**Expected Output:**

```json
{
  "status": "ok",
  "pid": 32122
}
```

---

## Step 3: Enforce UFW Perimeter Firewall

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
# Note: On remote cloud VMs with SSH daemon installed, run: sudo ufw allow OpenSSH
sudo ufw allow 'Nginx HTTP'
sudo ufw --force enable
sudo ufw status verbose
```

**Expected Output:**

```text
Status: active
Logging: on (low)
Default: deny (incoming), allow (outgoing), deny (routed)
New profiles: skip

To                         Action      From
--                         ------      ----
80/tcp (Nginx HTTP)        ALLOW IN    Anywhere
80/tcp (Nginx HTTP (v6))   ALLOW IN    Anywhere (v6)
```

---

