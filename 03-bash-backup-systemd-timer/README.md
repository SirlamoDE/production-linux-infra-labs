# Automated Backup & Retention Pipeline (Bash + `systemd.timer`)

Production disaster-recovery runbook demonstrating how to archive `/opt/devops-api` using a failure-hardened Bash script (`set -euo pipefail`), enforce atomic staging and SHA-256 verification, prune expired backups automatically, and schedule execution via a native `systemd` oneshot service and timer.

## Architecture & Pipeline Flow

```text
systemd.timer (02:00 UTC + 15m jitter) ──▶ systemd.service (Type=oneshot, flock) ──▶ backup-devops-api.sh ──▶ /var/backups/devops-api/*.tar.gz + .sha256
```

## Design & Security Rationale

| Control / Choice | Problem Solved & Attack Surface Mitigated |
| :--- | :--- |
| **`set -euo pipefail` + `IFS=$'\n\t'`** | Aborts immediately on non-zero exit codes, unset variables, or failing pipe stages—preventing silent failures or corrupt, empty archives. |
| **Atomic Staging (`mktemp -d` + `trap` + `mv`)** | Stages and verifies archives (`tar -tzf`) in an isolated temp directory before moving to `/var/backups/devops-api`, cleaning up partial files on exit or error. |
| **SHA-256 Sidecar Checksums (`sha256sum`)** | Generates cryptographic digests alongside each archive to detect silent bit-rot or transfer corruption prior to restoration. |
| **Restricted Backup Permissions (`0750` / `0640`)** | Locks `/var/backups/devops-api` to `root:root` (`0750`), preventing unprivileged local users from reading sensitive `.env` secrets inside archives. |
| **`flock` Concurrency Lock & I/O Throttling** | Uses `flock -n` to prevent overlapping backup runs and `Nice=10` / `IOSchedulingClass=best-effort` so `tar` compression never starves live `devops-api` or Nginx traffic. |
| **`systemd.timer` (`Persistent=true`)** | Replaces legacy `cron` with structured `journald` logging, randomized jitter (`15m`), and automatic catch-up execution if the host was powered off. |
| **Portable Relative Checksums (`cd` subshell)** | Runs `sha256sum` inside a `(cd "${STAGING_DIR}" && ...)` subshell so `.sha256` sidecars record bare filenames rather than ephemeral `/tmp/...` paths, ensuring `sha256sum -c` succeeds after `mv` or off-host restoration. |

## Step 1: Prepare the Backup Directory & Permissions

```bash
sudo mkdir -p /var/backups/devops-api
sudo chown root:root /var/backups/devops-api
sudo chmod 0750 /var/backups/devops-api
sudo ls -ld /var/backups/devops-api
```

**Expected Output:**

```text
drwxr-x--- 2 root root 4096 Dec  3 15:02 /var/backups/devops-api
```

## Step 2: Deploy the Production-Safe Backup Script

```bash
sudo tee /usr/local/bin/backup-devops-api.sh > /dev/null <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

readonly SOURCE_DIR="/opt/devops-api"
readonly BACKUP_DIR="/var/backups/devops-api"
readonly RETENTION_DAYS=7
readonly TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
readonly ARCHIVE_NAME="devops-api-${TIMESTAMP}.tar.gz"
readonly FINAL_ARCHIVE="${BACKUP_DIR}/${ARCHIVE_NAME}"
readonly FINAL_CHECKSUM="${FINAL_ARCHIVE}.sha256"

STAGING_DIR="$(mktemp -d /tmp/devops-api-backup.XXXXXX)"
cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

log() {
    printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1"
}

if [[ ! -d "${SOURCE_DIR}" ]]; then
    log "ERROR: Source directory ${SOURCE_DIR} does not exist." >&2
    exit 1
fi

mkdir -p "${BACKUP_DIR}"

log "Starting backup of ${SOURCE_DIR}..."
tar -czf "${STAGING_DIR}/${ARCHIVE_NAME}" \
    --exclude="node_modules" \
    -C "$(dirname "${SOURCE_DIR}")" \
    "$(basename "${SOURCE_DIR}")"

tar -tzf "${STAGING_DIR}/${ARCHIVE_NAME}" > /dev/null
(
    cd "${STAGING_DIR}"
    sha256sum "${ARCHIVE_NAME}" > "${ARCHIVE_NAME}.sha256"
)

chmod 0640 "${STAGING_DIR}/${ARCHIVE_NAME}" "${STAGING_DIR}/${ARCHIVE_NAME}.sha256"
mv "${STAGING_DIR}/${ARCHIVE_NAME}" "${FINAL_ARCHIVE}"
mv "${STAGING_DIR}/${ARCHIVE_NAME}.sha256" "${FINAL_CHECKSUM}"

log "Backup verified and stored: ${FINAL_ARCHIVE}"

DELETED_COUNT=$(find "${BACKUP_DIR}" -maxdepth 1 -type f \
    \( -name "devops-api-*.tar.gz" -o -name "devops-api-*.tar.gz.sha256" \) \
    -mtime +"${RETENTION_DAYS}" -print -delete | wc -l)

log "Retention cleanup complete. Pruned ${DELETED_COUNT} expired file(s)."
BASH

sudo chown root:root /usr/local/bin/backup-devops-api.sh
sudo chmod 0750 /usr/local/bin/backup-devops-api.sh
```

## Step 3: Run Manual Verification & Checksum Audit

```bash
sudo /usr/local/bin/backup-devops-api.sh
sudo bash -c 'cd /var/backups/devops-api && sha256sum -c devops-api-*.sha256'
```

**Expected Output:**

```text
[2026-12-03T15:05:44Z] Starting backup of /opt/devops-api...
[2026-12-03T15:05:44Z] Backup verified and stored: /var/backups/devops-api/devops-api-20261203T150544Z.tar.gz
[2026-12-03T15:05:44Z] Retention cleanup complete. Pruned 0 expired file(s).
devops-api-20261203T150544Z.tar.gz: OK
```

## Step 4: Configure `systemd` Oneshot Service & Persistent Timer

```bash
sudo tee /etc/systemd/system/devops-api-backup.service > /dev/null <<'UNIT'
[Unit]
Description=Automated Backup for devops-api
After=local-fs.target

[Service]
Type=oneshot
User=root
Group=root
ExecStart=/usr/bin/flock -n /run/devops-api-backup.lock /usr/local/bin/backup-devops-api.sh
Nice=10
IOSchedulingClass=best-effort
IOSchedulingPriority=7
UNIT

sudo tee /etc/systemd/system/devops-api-backup.timer > /dev/null <<'TIMER'
[Unit]
Description=Daily Backup Timer for devops-api

[Timer]
OnCalendar=*-*-* 02:00:00
RandomizedDelaySec=15m
Persistent=true

[Install]
WantedBy=timers.target
TIMER

sudo systemctl daemon-reload
sudo systemctl enable --now devops-api-backup.timer
sudo systemctl start devops-api-backup.service
sudo journalctl -u devops-api-backup.service -n 10 --no-pager
systemctl list-timers devops-api-backup.timer
```

**Expected Output:**

```text
Dec 03 16:10:18 dev-machine systemd[1]: Starting devops-api-backup.service - Automated Backup for devops-api...
Dec 03 16:10:18 dev-machine flock[28150]: [2026-12-03T15:10:18Z] Starting backup of /opt/devops-api...
Dec 03 16:10:18 dev-machine flock[28150]: [2026-12-03T15:10:18Z] Backup verified and stored: /var/backups/devops-api/devops-api-20261203T151018Z.tar.gz
Dec 03 16:10:18 dev-machine flock[28150]: [2026-12-03T15:10:18Z] Retention cleanup complete. Pruned 0 expired file(s).
Dec 03 16:10:18 dev-machine systemd[1]: devops-api-backup.service: Deactivated successfully.
Dec 03 16:10:18 dev-machine systemd[1]: Finished devops-api-backup.service - Automated Backup for devops-api.
NEXT                        LEFT LAST PASSED UNIT                    ACTIVATES                
Fri 2026-12-04 02:09:35 WAT   9h -         - devops-api-backup.timer devops-api-backup.service
```
