# Eduroam Port-Block Workaround — Cloudflare Tunnel + ntfy.sh

Eduroam (and similar restrictive networks) block outbound TCP to high ports
(>1024), so Vast.ai's SSH proxy ports (15000-30000) are unreachable. Only
ports 22 / 80 / 443 make it out.

This directory contains the workaround: the instance exposes its internal
SSH (port 22) over HTTPS 443 via a Cloudflare "quick tunnel," and publishes
the tunnel URL to an `ntfy.sh` topic we can poll — all traffic stays on 443.

## Flow

```
 eduroam firewall: allows only 22/80/443
  ┌──────────────┐                            ┌──────────────────┐
  │ local laptop │  HTTPS 443 ──►             │   ntfy.sh        │
  │              │  ◄── URL msg               │ (public relay)   │
  │              │                            └──────────────────┘
  │              │                                     ▲  URL
  │              │                                     │ publish
  │  ssh  ►◄     │                            ┌────────┴─────────┐
  │    :2222     │                            │  Vast.ai instance │
  │      ▲       │                            │  ┌─────────────┐  │
  │      │       │                            │  │ cloudflared │  │
  │  ┌───┴───┐   │    HTTPS 443               │  │  tunnel     │──┼─► tcp://localhost:22
  │  │ cfd   │───┼────────────────────────────┼─►│  --url      │  │
  │  │access │   │   (trycloudflare.com)      │  │  tcp://:22  │  │
  │  └───────┘   │                            │  └─────────────┘  │
  └──────────────┘                            └──────────────────┘
```

## Files

- `onstart.sh` — instance-side bootstrap. Runs once when the instance boots:
  1. Installs my SSH public key into `/root/.ssh/authorized_keys`
  2. Ensures `sshd` is running on port 22 inside the container
  3. Downloads `cloudflared` (static Linux binary, ~30 MB)
  4. Starts a quick tunnel: `cloudflared tunnel --url tcp://localhost:22`
  5. Extracts the `https://<words>.trycloudflare.com` URL from its log
  6. POSTs the URL to `https://ntfy.sh/<channel>`

- `resume.sh` — local-side reconnect helper (see below)

## Prereqs (already done on this machine)

- `~/.ssh/id_ed25519` (private) + `.pub` (public) exist
- `~/.local/bin/cloudflared` installed (download from cloudflare releases)
- `vastai` CLI auth'd, credit > $2

## How to use (first run or new session)

```bash
# 1. Pick an ntfy channel (unique random string you'll remember for this job)
CHANNEL=farmland-tunnel-$(openssl rand -hex 8)
echo "$CHANNEL" > /tmp/ntfy_channel.txt

# 2. Edit onstart.sh's final curl to point at your channel
sed -i "s/farmland-tunnel-[0-9a-f]*/${CHANNEL}/" onstart.sh

# 3. Find a Vast.ai GPU instance (RTX 4090, 0.99+ reliability, Iceland hosts work)
vastai search offers 'gpu_name=RTX_4090 reliability>0.99 cpu_ram>=60 disk_space>=200 rentable=true verified=true dph_total<0.60' --raw \
    | jq '.[0:5] | .[] | {id, dph_total, cpu_ram, disk_space, geolocation}'

# 4. Create instance with the onstart script
vastai create instance <OFFER_ID> \
    --image nvidia/cuda:12.2.0-devel-ubuntu22.04 \
    --disk 150 --ssh \
    --onstart /home/it-services/ros2_ws/src/airsim_farmland/vastai/tunnel/onstart.sh \
    --label airsim-farmland-cf

# 5. Wait 3-5 min, poll ntfy for the tunnel URL
until URL=$(curl -s "https://ntfy.sh/${CHANNEL}/json?poll=1&since=10m" \
    | grep -oE "https://[a-z0-9-]+\.trycloudflare\.com" | head -1) && [ -n "$URL" ]; do
    echo "waiting for tunnel..."; sleep 30
done
echo "URL: $URL"

# 6. Start local cloudflared bridge
nohup ~/.local/bin/cloudflared access tcp \
    --hostname "$(echo "$URL" | sed 's|https://||')" \
    --url tcp://127.0.0.1:2222 >/tmp/cfaccess.log 2>&1 &

# 7. SSH through it (instance ready)
ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/tmp/known_hosts_vast \
    root@127.0.0.1
```

## Notes / gotchas

- **trycloudflare.com URLs expire** when the `cloudflared` process on the
  instance dies. If the tunnel drops mid-session, re-run the onstart script
  on the instance to get a new URL (and a new ntfy publish).
- **ntfy.sh is a public relay**; pick a random channel so others can't snoop.
  Messages auto-expire after 12 hours.
- **Bandwidth via the tunnel** is limited by Cloudflare (≈ tens of MB/s for
  free tier). File transfers are fine for scripts/configs; for the final
  video (~100 MB), it's still quick. For bigger artifacts, stage them in an
  S3/GCS bucket and wget directly.
- **Port 2222 local** can clash with other tools; change `--url tcp://:2222`
  if needed.
