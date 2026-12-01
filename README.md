# Production Linux & Cloud-Native Infrastructure Runbooks

Hands-on reference architectures and automation scripts for deploying, securing, and operating self-hosted and cloud workloads on Ubuntu 24.04 LTS and AWS.

| Lab | Domain | Key Technologies |
| :--- | :--- | :--- |
| [01 — Non-Root Service Deployment & Sandboxing](./01-systemd-service-hardening/README.md) | Linux Process & Kernel Security | `systemd` drop-ins, `nologin` service accounts, `systemd-analyze security`, `ss`, `jq` |
| 02 — Reverse Proxy & Perimeter Firewall *(In Progress)* | Network Security & Ingress | Nginx, loopback binding (`127.0.0.1`), `UFW` |

