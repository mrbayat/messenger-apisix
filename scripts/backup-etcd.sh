#!/bin/bash

BACKUP_DIR="./backups"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="${BACKUP_DIR}/etcd_backup_${TIMESTAMP}.db"

mkdir -p "${BACKUP_DIR}"

echo "Creating etcd backup..."

docker exec apisix-etcd etcdctl snapshot save /tmp/backup.db

docker cp apisix-etcd:/tmp/backup.db "${BACKUP_FILE}"

docker exec apisix-etcd rm /tmp/backup.db

echo "Backup created: ${BACKUP_FILE}"

find "${BACKUP_DIR}" -name "etcd_backup_*.db" -mtime +7 -delete

echo "Old backups cleaned up (kept last 7 days)"

