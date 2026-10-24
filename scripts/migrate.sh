#!/bin/sh
# Run APISIX config migrations, then keep the container alive so compose restarts re-run them.
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
MARKER="${MIGRATE_MARKER:-/tmp/migrate.ok}"

rm -f "$MARKER"
python3 "${ROOT_DIR}/scripts/lib/apisix_config.py" migrate
: > "$MARKER"

# One-shot mode for local CLI usage
if [ "${MIGRATE_ONCE:-0}" = "1" ]; then
  exit 0
fi

echo "Migrations applied; waiting for container restart to re-run..."
exec tail -f /dev/null
