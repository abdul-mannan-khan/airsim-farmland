#!/bin/bash
# Farmland instance onstart — sets up Cloudflare tunnel so eduroam can SSH in
set +e
exec >/tmp/onstart.log 2>&1
echo "=== onstart: $(date) ==="

# 1. install my SSH public key
mkdir -p /root/.ssh
KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILvsDuTCmncCK+wD3td0nJoLt8DI8MC3baidacb7bDM7 farmland-setup'
grep -qF "AAAAC3NzaC1lZDI1NTE5AAAAILvsDuTCmncCK+wD3td0nJoLt8DI8MC3baidacb7bDM7" \
    /root/.ssh/authorized_keys 2>/dev/null || echo "$KEY" >> /root/.ssh/authorized_keys
chmod 700 /root/.ssh
chmod 600 /root/.ssh/authorized_keys
echo "  key installed"

# 2. make sure sshd is running on port 22 inside the container
apt-get update -qq >/dev/null
apt-get install -y -qq openssh-server curl ca-certificates >/dev/null
mkdir -p /run/sshd
pgrep -x sshd >/dev/null || /usr/sbin/sshd -p 22
echo "  sshd pid: $(pgrep -x sshd | head -1)"

# 3. download cloudflared (static binary)
if [ ! -x /usr/local/bin/cloudflared ]; then
    curl -fsL \
        https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
        -o /usr/local/bin/cloudflared
    chmod +x /usr/local/bin/cloudflared
fi
/usr/local/bin/cloudflared --version
echo "  cloudflared installed"

# 4. start a quick tunnel exposing container:22 over HTTPS
nohup /usr/local/bin/cloudflared tunnel --no-autoupdate \
    --url tcp://localhost:22 \
    --logfile /tmp/cf.log \
    >/dev/null 2>&1 &

# 5. wait for the trycloudflare URL to appear
URL=""
for i in $(seq 1 30); do
    URL=$(grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" /tmp/cf.log 2>/dev/null | head -1)
    [ -n "$URL" ] && break
    sleep 2
done
echo "  tunnel URL: ${URL}"

# 6. publish URL to ntfy so my local machine can pick it up
curl -sS -H 'Title: Farmland tunnel' \
    -d "${URL}" \
    "https://ntfy.sh/farmland-tunnel-82307c1cb7deaca7" || echo "  ntfy publish failed"

echo "=== onstart done ==="
