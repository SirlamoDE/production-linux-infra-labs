#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
# Ensure newly created backup files are readable only by root (600)
umask 077

readonly SOURCE_DIR="/opt/devops-api"
readonly BACKUP_DIR="/var/backups/devops-api"
readonly RETENTION_DAYS=7
readonly TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
readonly ARCHIVE_NAME="devops-api-${TIMESTAMP}.tar.gz"
readonly FINAL_ARCHIVE="${BACKUP_DIR}/${ARCHIVE_NAME}"
readonly FINAL_CHECKSUM="${FINAL_ARCHIVE}.sha256"


# Create isolated staging directory and ensure cleanup on exit or error
STAGING_DIR="$(mktemp -d /tmp/devops-api-backup.XXXXXX)"
cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

log() {
    printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1"
}


# 1. Pre-flight validation
if [[ ! -d "${SOURCE_DIR}" ]]; then
    log "ERROR: Source directory ${SOURCE_DIR} does not exist." >&2
    exit 1
fi

mkdir -p "${BACKUP_DIR}"

# 2. Build compressed archive in staging (excluding node_modules if reproducible)
log "Starting backup of ${SOURCE_DIR}..."
tar -czf "${STAGING_DIR}/${ARCHIVE_NAME}" \
    --exclude="node_modules" \
    -C "$(dirname "${SOURCE_DIR}")" \
    "$(basename "${SOURCE_DIR}")"

# 3. Verify archive readability & generate SHA-256 checksum
tar -tzf "${STAGING_DIR}/${ARCHIVE_NAME}" > /dev/null
(
    cd "${STAGING_DIR}"
    sha256sum "${ARCHIVE_NAME}" > "${ARCHIVE_NAME}.sha256"
)

# 4. Atomically move verified artifacts into production backup directory
chmod 0640 "${STAGING_DIR}/${ARCHIVE_NAME}" "${STAGING_DIR}/${ARCHIVE_NAME}.sha256"
mv "${STAGING_DIR}/${ARCHIVE_NAME}" "${FINAL_ARCHIVE}"
mv "${STAGING_DIR}/${ARCHIVE_NAME}.sha256" "${FINAL_CHECKSUM}"

log "Backup verified and stored: ${FINAL_ARCHIVE}"

# 5. Enforce retention policy (prune backups older than RETENTION_DAYS)
DELETED_COUNT=$(find "${BACKUP_DIR}" -maxdepth 1 -type f \
    \( -name "devops-api-*.tar.gz" -o -name "devops-api-*.tar.gz.sha256" \) \
    -mtime +"${RETENTION_DAYS}" -print -delete | wc -l)

log "Retention cleanup complete. Pruned ${DELETED_COUNT} expired file(s)."

