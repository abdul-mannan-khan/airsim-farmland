#!/bin/bash
# Autonomous onstart — no SSH needed.
#
# Bakes rclone config inline, pulls the v10 chain from gdrive, and runs
# it under nohup. The instance will self-destroy when the chain finishes.
#
# Use when the cloudflared quick-tunnel path is flaky and we just need
# the render to complete. Status is visible by polling gdrive from
# outside.
#
# Before embedding this in `vastai create ... --onstart`, the placeholder
# lines below must be filled via a sed pass:
#     sed -e "s|__RCLONE_CONF_B64__|$(base64 -w0 ~/.config/rclone/rclone.conf)|" \
#         -e "s|__VAST_API_KEY__|$(cat ~/.config/vastai/vast_api_key)|" \
#         -e "s|__INSTANCE_ID__|$CONTRACT|" \
#         onstart_autonomous.sh > /tmp/onstart_filled.sh
set +e
exec >/tmp/onstart.log 2>&1
echo "=== onstart_autonomous: $(date -u +%FT%TZ) ==="

# 1. Install minimum deps
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq curl ca-certificates unzip python3-pip >/dev/null 2>&1
curl -fsS https://rclone.org/install.sh | bash >/dev/null 2>&1
pip3 install --quiet vastai >/dev/null 2>&1
echo "  rclone: $(rclone --version | head -1)"
echo "  vastai: $(which vastai)"

# 2. Install rclone config + vastai key (baked in below, base64'd)
mkdir -p /root/.config/rclone /root/.config/vastai
echo "__RCLONE_CONF_B64__" | base64 -d > /root/.config/rclone/rclone.conf
echo "__VAST_API_KEY__" > /root/.config/vastai/vast_api_key
chmod 600 /root/.config/rclone/rclone.conf /root/.config/vastai/vast_api_key
echo "  rclone gdrive test:"
rclone lsd gdrive:airsim_farmland_scripts/ 2>&1 | head -3

# 3. Pull the chain script
mkdir -p /workspace
cd /workspace
rclone copy gdrive:airsim_farmland_scripts/autonomous_chain_v19.sh /workspace/ 2>&1 | tail -3
chmod +x /workspace/autonomous_chain_v19.sh
[ -f /workspace/autonomous_chain_v19.sh ] || { echo "FATAL: chain pull failed"; exit 1; }

# 4. Launch chain under nohup
INSTANCE_ID="__INSTANCE_ID__" nohup /workspace/autonomous_chain_v19.sh \
    > /workspace/v19_out.log 2>&1 &
CHAIN_PID=$!
disown $CHAIN_PID 2>/dev/null
echo "  chain launched: pid $CHAIN_PID"

echo "=== onstart_autonomous done ==="
