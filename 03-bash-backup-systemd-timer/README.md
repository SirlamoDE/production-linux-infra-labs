# Lab 03: Production-Safe Bash Backup Pipeline & `systemd.timer`

## Objective
Replace legacy `cron` jobs with an atomic, failure-hardened Bash backup pipeline for `/opt/devops-api` featuring SHA-256 integrity verification, 7-day retention pruning, `flock` concurrency protection, and native `systemd` timer scheduling with `journald` observability.

## Security & Reliability Controls

| Control | Implementation | Mitigated Failure Mode |
| :--- | :--- | :--- |
| **Strict Execution Mode** | `set -euo pipefail` + `IFS=$'\n\t'` | Aborts immediately on non-zero exit codes, unset variables, or failed pipeline stages instead of producing empty/corrupt backups. |
| **Atomic Staging & Cleanup** | `mktemp -d` + `trap cleanup EXIT` + `mv` | Ensures partial archives are removed on interruption and backups appear atomically only after `tar -tzf` succeeds. |
| **Cryptographic Integrity** | `sha256sum` sidecar generation | Detects silent archive corruption or transfer bit-rot prior to restoration. |
| **Concurrency Lock** | `/usr/bin/flock -n /run/devops-api-backup.lock` | Prevents overlapping `tar` processes if manual execution collides with scheduled timer triggers. |
| **Resource Throttling** | `Nice=10` & `IOSchedulingClass=best-effort` | Prevents backup compression from starving live `devops-api` or Nginx processes of CPU/disk I/O. |
| **Persistent Scheduling** | `OnCalendar=*-*-* 02:00:00`, `RandomizedDelaySec=15m`, `Persistent=true` | Avoids thundering-herd spikes and automatically catches up missed runs if the host was offline. |

## Verification Evidence
- Manual dry-run and `systemd` oneshot trigger verified in `journalctl -u devops-api-backup.service`.
- Archive integrity confirmed via `sha256sum -c devops-api-*.sha256` (`OK`).
- Next scheduled execution confirmed via `systemctl list-timers devops-api-backup.timer`.
