#!/usr/bin/env bash
# spawn_autonomous.sh — create a vastai instance that runs v10 without SSH.
#
# Unlike resume.sh, this one:
#   - Bakes rclone + vastai creds into the onstart script.
#   - Pulls autonomous_chain_v10.sh from gdrive and runs it.
#   - No tunnel, no SSH, no ntfy — status visible only via gdrive.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

log() { echo -e "\033[0;32m[SPAWN]\033[0m $*"; }

# 1. Pick an offer (same as resume.sh)
log "searching for RTX 4090 offers"
OFFER_ID=$(vastai search offers \
    'gpu_name=RTX_4090 reliability>0.99 cpu_ram>=60 disk_space>=400 rentable=true verified=true inet_down>=500 dph_total<0.60' \
    --raw 2>/dev/null | python3 -c "
import json, sys
offers = json.load(sys.stdin)
offers.sort(key=lambda o: (-o.get('reliability2',0), o.get('dph_total',999)))
print(offers[0]['id'] if offers else '')
")
[ -z "$OFFER_ID" ] && { echo "no offers"; exit 1; }
log "picked offer: $OFFER_ID"

# 2. Build filled onstart script
RCLONE_B64=$(base64 -w0 ~/.config/rclone/rclone.conf)
VAST_KEY=$(cat ~/.config/vastai/vast_api_key | head -1)
FILLED="/tmp/onstart_autonomous_filled_$$.sh"

# Use | as delimiter since the base64 may contain / chars
sed \
    -e "s|__RCLONE_CONF_B64__|$RCLONE_B64|" \
    -e "s|__VAST_API_KEY__|$VAST_KEY|" \
    "${ROOT}/onstart_autonomous.sh" > "${FILLED}"
chmod +x "${FILLED}"

# 3. Create instance — use a PLACEHOLDER for INSTANCE_ID, then patch via vastai's
# ability to set env. Actually vastai passes contract as VAST_CONTAINERLABEL env
# at runtime — we can use that.
# Simpler: use a two-stage approach — patch INSTANCE_ID after we know the contract.
# But vastai doesn't allow modifying onstart after create. So use env var approach.
# We'll use $VAST_CONTAINERLABEL which vastai sets automatically.
sed -i 's|INSTANCE_ID="__INSTANCE_ID__"|INSTANCE_ID="${VAST_CONTAINERLABEL:-${INSTANCE_ID:-0}}"|' "${FILLED}"

log "creating instance with autonomous onstart"
RESULT=$(vastai create instance "$OFFER_ID" \
    --image nvidia/cuda:12.2.0-devel-ubuntu22.04 \
    --disk 350 --ssh \
    --onstart "$FILLED" \
    --label airsim-farmland-v10-auto \
    --raw 2>/dev/null)
CONTRACT=$(echo "$RESULT" | python3 -c "import json,sys; print(json.load(sys.stdin).get('new_contract',''))")
echo "$CONTRACT" > /tmp/vastai_instance.txt
log "contract: $CONTRACT"
log "no SSH — monitor via gdrive:airsim_farmland_logs/autonomous_v10.log"
log "destroy manually if stuck: vastai destroy instance $CONTRACT"

rm -f "${FILLED}"
