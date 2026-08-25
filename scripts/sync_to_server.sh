#!/bin/bash
# =====================================================================
# Sync the ble-chip project to the EDA server (192.168.100.102).
# Canonical source of truth stays in the local workspace; heavy EDA
# runs happen inside the IIC-OSIC-TOOLS container on the server.
# =====================================================================
set -euo pipefail

SRV="${BLE_SRV:-fireflyer@192.168.100.102}"
KEY="${BLE_KEY:-$HOME/.ssh/id_ed25519}"
PROJ_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJ_NAME="$(basename "${PROJ_DIR}")"
DST="/home/fireflyer/designs/${PROJ_NAME}"

rsync -avz -e "ssh -i ${KEY} -o BatchMode=yes" \
    --exclude '.git' --exclude 'build' --exclude '*.vcd' \
    --exclude 'obj_dir' --exclude '.DS_Store' \
    "${PROJ_DIR}/" "${SRV}:${DST}/"

echo "[sync] ${PROJ_DIR}/ -> ${SRV}:${DST}/"
