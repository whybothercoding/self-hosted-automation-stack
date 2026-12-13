#!/usr/bin/env bash
set -euo pipefail

# -------------------------------------------------------
# maintenance.sh — Routine Docker cleanup and health summary
#
# Usage: ./scripts/maintenance.sh
#
# Prunes dangling images and old build cache, reports root disk
# usage and container status, and optionally sends a summary to
# MAINTENANCE_DISCORD_WEBHOOK_URL if set. Never restarts containers.
# -------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

cd "$PROJECT_DIR"

if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi

echo "=== Stack Maintenance ($(date -u '+%Y-%m-%d %H:%M:%S UTC')) ==="

echo ""
echo "--- Pruning dangling images ---"
IMAGE_PRUNE_OUT=$(docker image prune -f)
echo "$IMAGE_PRUNE_OUT"

echo ""
echo "--- Pruning build cache (>168h) ---"
BUILDER_PRUNE_OUT=$(docker builder prune -f --filter "until=168h")
echo "$BUILDER_PRUNE_OUT"

echo ""
echo "--- Disk usage (/) ---"
DISK_USAGE=$(df -h /)
echo "$DISK_USAGE"

echo ""
echo "--- Container status ---"
CONTAINER_STATUS=$(docker compose ps)
echo "$CONTAINER_STATUS"

if [ -n "${MAINTENANCE_DISCORD_WEBHOOK_URL:-}" ]; then
  echo ""
  echo "--- Sending summary to Discord webhook ---"
  DISK_LINE=$(printf '%s\n' "$DISK_USAGE" | awk 'NR==2 {printf "%s used / %s avail (%s)", $3, $4, $5}')
  RECLAIMED=$(printf '%s\n' "$IMAGE_PRUNE_OUT" | grep -i "Total reclaimed space" || echo "Total reclaimed space: 0B")
  SUMMARY="Stack Maintenance Summary\nDisk (/): ${DISK_LINE}\nImages: ${RECLAIMED}"
  PAYLOAD=$(printf '{"content":"%s"}' "$(printf '%s' "$SUMMARY" | sed 's/\\/\\\\/g; s/"/\\"/g')")
  if ! curl -sf -H "Content-Type: application/json" -d "$PAYLOAD" "$MAINTENANCE_DISCORD_WEBHOOK_URL" >/dev/null; then
    echo "WARNING: Failed to post maintenance summary to Discord webhook" >&2
  fi
fi

echo ""
echo "=== Maintenance complete ==="
