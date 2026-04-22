#!/usr/bin/env bash
# =============================================================================
# Resume farmland deployment after a break.
#
# Creates a new Vast.ai instance with the cloudflared tunnel onstart,
# polls ntfy.sh for the tunnel URL, starts the local cloudflared access
# bridge, and leaves you with a working ssh on port 2222.
#
# Usage:
#   export GH_USER=<your-gh-user>
#   export GH_PAT=ghp_xxxxxxxxxxxxx   # repo scope, short-lived
#   bash resume.sh
#
# After SSH is up, scp the vastai/ folder to /workspace/ on the instance
# and run 01..05 as documented in ../README.md
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SCRIPTS_DIR="$(dirname "$ROOT")"

: "${GH_USER:?set GH_USER before running}"
: "${GH_PAT:?set GH_PAT before running}"

log() { echo -e "\033[0;32m[RESUME]\033[0m $*"; }

# 1. Pick channel
CHANNEL="farmland-tunnel-$(openssl rand -hex 8)"
echo "$CHANNEL" > /tmp/ntfy_channel.txt
log "ntfy channel: $CHANNEL"

# 2. Patch onstart.sh to use this channel (the final curl line)
ONSTART="/tmp/farmland_onstart_$$.sh"
sed "s|ntfy.sh/farmland-tunnel-[0-9a-f]*|ntfy.sh/${CHANNEL}|" \
    "${ROOT}/onstart.sh" > "${ONSTART}"
chmod +x "${ONSTART}"

# 3. Find a suitable offer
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

# 4. Create instance
RESULT=$(vastai create instance "$OFFER_ID" \
    --image nvidia/cuda:12.2.0-devel-ubuntu22.04 \
    --disk 350 --ssh \
    --onstart "$ONSTART" \
    --label airsim-farmland-cf \
    --raw 2>/dev/null)
CONTRACT=$(echo "$RESULT" | python3 -c "import json,sys; print(json.load(sys.stdin).get('new_contract',''))")
echo "$CONTRACT" > /tmp/vastai_instance.txt
log "contract: $CONTRACT"

# 5. Wait for tunnel URL on ntfy
log "waiting for tunnel URL (3-5 min)"
URL=""
for i in $(seq 1 30); do
    resp=$(curl -s "https://ntfy.sh/${CHANNEL}/json?poll=1&since=10m" 2>/dev/null || true)
    URL=$(echo "$resp" | python3 -c "
import sys, json
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    try:
        d = json.loads(line)
        m = d.get('message','')
        if 'trycloudflare.com' in m:
            print(m); break
    except: pass
")
    [ -n "$URL" ] && break
    echo "  [$i/30] waiting..."; sleep 30
done
[ -z "$URL" ] && { echo "no URL after 15 min; check instance"; exit 1; }
echo "$URL" > /tmp/tunnel_url.txt
log "URL: $URL"

# 6. Start local cloudflared access bridge on 2222
pkill -f "cloudflared access tcp" 2>/dev/null || true
nohup ~/.local/bin/cloudflared access tcp \
    --hostname "$(echo "$URL" | sed 's|https://||')" \
    --url tcp://127.0.0.1:2222 \
    >/tmp/cfaccess.log 2>&1 &
log "cloudflared access pid: $!"
sleep 5

# 7. Verify SSH
if ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast \
       -o ConnectTimeout=15 -p 2222 root@127.0.0.1 'echo CONNECTED' 2>&1 | grep -q CONNECTED; then
    log "ssh works"
else
    log "ssh FAILED — investigate /tmp/cfaccess.log"
    exit 1
fi

# 8. Upload the scripts
log "uploading vastai/ to /workspace/"
ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast \
    -p 2222 root@127.0.0.1 'mkdir -p /workspace'
scp -P 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast \
    -r "${SCRIPTS_DIR}" root@127.0.0.1:/workspace/ >/dev/null

log "READY."
log ""
log "  instance: $CONTRACT"
log "  ssh:     ssh -p 2222 -o UserKnownHostsFile=/tmp/known_hosts_vast root@127.0.0.1"
log ""
log "  kick off step 01 inside tmux:"
cat <<EOF
    ssh -p 2222 root@127.0.0.1
    apt-get install -y tmux
    tmux new-session -d -s build \\
        "export GH_USER=$GH_USER; export GH_PAT=$GH_PAT; \\
         bash /workspace/vastai/01_clone_and_build_ue5.sh 2>&1 | tee /workspace/01_build.log; \\
         touch /workspace/01_done.flag"
    tmux attach -t build   # Ctrl-b d to detach
EOF
log ""
log "when done:  vastai destroy instance $CONTRACT"
