#!/bin/bash

if [ -z "$1" ]; then
  echo "Usage: $0 <backup-file>"
  echo "Example: $0 ./backups/etcd_backup_20250101_120000.db"
  exit 1
fi

BACKUP_FILE="$1"

if [ ! -f "${BACKUP_FILE}" ]; then
  echo "Error: Backup file not found: ${BACKUP_FILE}"
  exit 1
fi

echo "WARNING: This will restore etcd from backup and restart all services."
read -p "Are you sure you want to continue? [y/N] " -n 1 -r
echo

if [[ ! $REPLY =~ ^[Yy]$ ]]; then
  echo "Restore cancelled."
  exit 0
fi

echo "Stopping APISIX services..."
docker-compose stop apisix apisix-dashboard

echo "Stopping etcd..."
docker-compose stop etcd

echo "Restoring backup..."
docker cp "${BACKUP_FILE}" apisix-etcd:/tmp/backup.db

docker-compose start etcd

sleep 5

docker exec apisix-etcd etcdctl snapshot restore /tmp/backup.db \
  --data-dir=/etcd-data-new \
  --name=etcd-node-1 \
  --initial-cluster=etcd-node-1=http://etcd:2380 \
  --initial-advertise-peer-urls=http://etcd:2380

docker-compose restart etcd

sleep 10

echo "Starting APISIX services..."
docker-compose start apisix apisix-dashboard

echo "Restore completed!"

