#!/bin/bash
# =====================================================================
# Sync the project to the server and run a command inside a throwaway
# IIC-OSIC-TOOLS container there, with the project mounted at
# /foss/designs/ble-chip.
#
# Usage: ./scripts/run_in_container.sh "make sim-whitening"
#        IIC_IMG=... ./scripts/run_in_container.sh "make synth"
# =====================================================================
set -euo pipefail

SRV="${BLE_SRV:-fireflyer@192.168.100.102}"
KEY="${BLE_KEY:-$HOME/.ssh/id_ed25519}"
IMG="${IIC_IMG:-hpretl/iic-osic-tools:latest}"
PROJ_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJ_NAME="$(basename "${PROJ_DIR}")"
DST="/home/fireflyer/designs/${PROJ_NAME}"

# 1) sync sources to the server
"${PROJ_DIR}/scripts/sync_to_server.sh" > /dev/null

# 2) run the command inside the container on the server
ssh -i "${KEY}" -o BatchMode=yes "${SRV}" \
    "docker run --rm --user \$(id -u):\$(id -g) \
     -v ${DST}:${DST} ${IMG} --skip \
     bash -lc 'cd ${DST} && $*'"
