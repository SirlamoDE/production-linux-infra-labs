# Production Linux & Cloud-Native Infrastructure Runbooks

Hands-on reference architectures and automation scripts for deploying, securing, and operating self-hosted and cloud workloads on Ubuntu 24.04 LTS and AWS.

| Lab | Domain | Key Technologies |
| :--- | :--- | :--- |
| [01 — Non-Root Service Deployment & Sandboxing](./01-systemd-service-hardening/README.md) | Linux Process & Kernel Security | `systemd` drop-ins, `nologin` service accounts, `systemd-analyze security`, `ss`, `jq` |
| [02 — Reverse Proxy & Perimeter Firewall](./02-nginx-reverse-proxy-ufw/README.md) | Network Security & Ingress | Nginx, loopback binding (`127.0.0.1`), `UFW` |
| [03 — Automated Backup & Retention Pipeline](./03-bash-backup-systemd-timer/README.md) | Bash Automation & Disaster Recovery | `bash` (`set -euo pipefail`), `tar`, `sha256sum`, `flock`, `systemd.timer` |
| [04 — Containerization & Compose Hardening](./04-docker-compose-hardening/README.md) | Container Security & Orchestration | Multi-stage `Dockerfile`, non-root user (`10001`), `read_only` rootfs, `cap_drop`, `HEALTHCHECK` |
| 05 — AWS VPC, EC2 & Least-Privilege IAM *(Next)* | Cloud Infrastructure & Networking | AWS VPC, Security Groups, IAM Roles, EC2 |
