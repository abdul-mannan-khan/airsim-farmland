#!/usr/bin/env bash
# Reconnect to the still-running vastai instance after local PC reboot.
# Assumes remote cloudflared tunnel on the instance is alive (it survives
# your PC shutdown — only the local access bridge dies).
#
# If this fails, the instance likely self-destroyed (success or deadline)
# — check gdrive for what landed, then use resume.sh to start fresh.
set -euo pipefail

INSTANCE_ID="35014840"
TUNNEL_URL="currency-gives-moon-october.trycloudflare.com"

log() { echo -e "\033[0;32m[RECONNECT]\033[0m $*"; }

# Is the instance still alive on vast.ai?
log "checking instance ${INSTANCE_ID}..."
STATUS=$(vastai show instance "${INSTANCE_ID}" --raw 2>/dev/null | \
    python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('actual_status','gone'))" 2>/dev/null || echo "gone")
log "instance status: ${STATUS}"

if [ "${STATUS}" != "running" ]; then
    echo "Instance is no longer running. Autonomous chain either completed (check gdrive) or was destroyed."
    echo "Next step: rclone ls gdrive:airsim_farmland_demo/ / ue5_cache/ / docker/ / logs/"
    exit 1
fi

# Re-start local cloudflared access bridge on :2222
pkill -f "cloudflared access tcp" 2>/dev/null || true
nohup ~/.local/bin/cloudflared access tcp \
    --hostname "${TUNNEL_URL}" \
    --url tcp://127.0.0.1:2222 \
    >/tmp/cfaccess.log 2>&1 &
log "local bridge pid: $!"
sleep 5

# Verify SSH
if ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast \
       -o ConnectTimeout=15 -p 2222 root@127.0.0.1 'echo CONNECTED' 2>&1 | grep -q CONNECTED; then
    log "SSH back up"
else
    log "SSH FAILED — remote cloudflared on instance may have died"
    log "Try spinning up a fresh instance via resume.sh"
    exit 1
fi

# Print current state
SSH="ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast -p 2222 root@127.0.0.1"
echo
log "=== current state on instance ==="
$SSH 'echo TMUX:; tmux ls 2>/dev/null; echo; echo LOG TAIL:; tail -15 /workspace/autonomous.log 2>/dev/null; echo; echo FLAGS:; ls /workspace/*_done.flag 2>/dev/null'
echo
log "SSH: ssh -p 2222 -o UserKnownHostsFile=/tmp/known_hosts_vast root@127.0.0.1"
