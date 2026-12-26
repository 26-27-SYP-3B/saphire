#!/usr/bin/env bash
set -euo pipefail

# The Compose file lives one directory above this script. Resolve it from the script,
# not from the caller's current directory, so ./server/setup.sh works from anywhere.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
cd "${PROJECT_DIR}"

# Rebuild every Compose service without cached layers. The named volumes are deliberately
# left alone: rebuilding the image must not erase the database or the music library.
docker compose build --no-cache
docker compose up -d
docker compose ps
