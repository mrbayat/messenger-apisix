#!/bin/sh
# Apply one upstream (shared base + env nodes overlay).
#
# Usage:
#   APISIX_ENV=local ./scripts/apply-upstream.sh <upstream-id>
set -eu

ROOT_DIR="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
APISIX_ENV="${APISIX_ENV:-local}"
export APISIX_ENV
export APISIX_ADMIN_URL="${APISIX_ADMIN_URL:-http://127.0.0.1:9180}"
export APISIX_ADMIN_KEY="${APISIX_ADMIN_KEY:?APISIX_ADMIN_KEY is required}"

INPUT="${1:?usage: APISIX_ENV=local|develop|qa $0 <upstream-id>}"
ID="$(basename "$INPUT" .json)"

exec python3 "${ROOT_DIR}/scripts/lib/apisix_config.py" apply-upstream "$ID"
