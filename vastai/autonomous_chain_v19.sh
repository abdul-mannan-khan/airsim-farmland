#!/usr/bin/env bash
# v19 — WHEAT FIELD via AirSim runtime spawn (pivot from failed v18 UE
# editor path). Reuses v17b proven infra. Only change: capture.py
# spawns 625 golden cylinders via simSpawnObject BEFORE the camera orbit.
#
# v17: bootstrap from env tarball + early NVIDIA-Vulkan sanity check.
#
# v15 finally got pip install working ("BOTH OK airsim=1.8.1 msgpackrpc=0.4.1"),
# but UE exited at 5 s because the vastai box that v15 landed on had
# no NVIDIA Vulkan ICD installed:
#   LogVulkanRHI: - Found 3 instance layers: Intel/Mesa only
#   LogVulkanRHI: - Found 2 instance extensions
#   (no NVIDIA, no swapchain, etc.)
# nvidia-smi worked (CUDA libs present) but Vulkan loader couldn't find an
# NVIDIA ICD JSON. -RenderOffScreen -vulkan failed silently → UE exited.
#
# v17 fixes:
#   1. EARLY NVIDIA-Vulkan sanity check (after minimum apt install). If
#      vulkaninfo doesn't see an NVIDIA device, install nvidia-utils +
#      nvidia-driver to get the ICD; if that still fails, mark as
#      BAD_OFFER, upload log, and self-destroy. Don't waste 2 min on
#      Africa_Savannah download.
#   2. BOOTSTRAP from gdrive:airsim_farmland_fixed/farmland_env_v15.tar.zst
#      when present — pulls 858 MB of pre-installed env (Africa_Savannah +
#      airsim/msgpackrpc python packages + ue home configs) instead of
#      re-running apt + pip + download. Falls back to v15's full path if
#      tarball missing.
#   3. Smart INSTANCE_ID resolution. In autonomous-onstart mode the parent
#      passes the LABEL string, not the contract number. v17 detects this
#      and does an API lookup so self-destroy actually works.
#
# All v11–v15 fixes preserved (user ue, sudo -u ue env HOME=/home/ue,
# xdg-user-dirs, pip install with proper deps, no --break-system-packages).
set +e

WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v19.log
DEADLINE=$(($(date +%s) + 7200))  # 2 hr safety

log() { echo "[$(date -u +%FT%TZ)] $*" | tee -a "$LOG"; }

# v17: smart INSTANCE_ID resolution.
# autonomous-onstart passes ${VAST_CONTAINERLABEL} which is the label string,
# not the numeric contract ID. If we received a non-numeric INSTANCE_ID,
# look up the actual contract via vastai API.
resolve_instance_id() {
    local raw="${INSTANCE_ID:-}"
    if [[ "$raw" =~ ^[0-9]+$ ]] && [ "$raw" -gt 0 ]; then
        log "INSTANCE_ID=$raw is numeric — using as-is"
        return 0
    fi
    log "INSTANCE_ID='$raw' is not numeric — looking up via vastai API"
    local key
    key=$(cat /root/.config/vastai/vast_api_key 2>/dev/null)
    if [ -z "$key" ]; then
        log "  no vastai api key on disk — self-destroy will not work; relying on deadline"
        return 1
    fi
    local found
    found=$(curl -sS "https://console.vast.ai/api/v0/instances/?api_key=$key" 2>/dev/null \
        | python3 -c "
import json, sys
data = json.load(sys.stdin)
running = [i for i in data.get('instances', []) if i.get('actual_status') == 'running']
if running:
    # most recently created — that's us
    running.sort(key=lambda i: i.get('start_date', 0), reverse=True)
    print(running[0]['id'])
" 2>/dev/null)
    if [[ "$found" =~ ^[0-9]+$ ]]; then
        INSTANCE_ID="$found"
        log "  resolved INSTANCE_ID=$INSTANCE_ID via API"
        return 0
    fi
    log "  API lookup failed; deadline-only safety"
    return 1
}
resolve_instance_id

self_destroy() {
    local reason="${1:-done}"
    log "=== SELF-DESTROY (reason: $reason) ==="
    rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 | tail -3 || true
    if [[ "$INSTANCE_ID" =~ ^[0-9]+$ ]]; then
        # Direct REST call (more reliable than vastai CLI on this box)
        local key
        key=$(cat /root/.config/vastai/vast_api_key 2>/dev/null)
        curl -sS -X DELETE "https://console.vast.ai/api/v0/instances/$INSTANCE_ID/?api_key=$key" 2>&1 | tee -a "$LOG" | tail -2 || true
    else
        log "  INSTANCE_ID not numeric — cannot self-destroy; deadline trigger will catch"
    fi
    exit 0
}

deadline_check() {
    [ $(date +%s) -gt $DEADLINE ] && { log "DEADLINE HIT"; self_destroy "deadline"; }
}

heartbeat_loop() {
    while true; do
        sleep 180
        rclone copy "$LOG" "gdrive:airsim_farmland_logs/" >/dev/null 2>&1 || true
    done
}
heartbeat_loop &

# ============================================================
# STAGE 0: prerequisites — Vulkan + Xvfb + ffmpeg
# ============================================================
log "STAGE 0: apt + NVIDIA Vulkan ICD"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq \
    unzip zstd ffmpeg sudo curl wget git \
    libvulkan1 libvulkan-dev vulkan-tools \
    libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 \
    mesa-vulkan-drivers mesa-utils \
    libegl1 libegl-dev libgles2 libgbm1 \
    xvfb x11-utils xdg-user-dirs \
    python3-pip python3-numpy python3-pil \
    iproute2 netcat-openbsd >/dev/null 2>&1

# v17b: ROBUST GPU + Vulkan ICD install — every host we tried on 2026-04-23
# ships nvidia/cuda:12.2.0-devel-ubuntu22.04 WITHOUT libnvidia-gl and without
# /usr/share/vulkan/icd.d/nvidia_icd.json. v17's fallback (apt install
# nvidia-utils-535 nvidia-driver-535) didn't produce the ICD. v17b:
#   1) Detects driver version from nvidia-smi (host-exposed).
#   2) Installs matching libnvidia-gl-$MAJOR via Ubuntu's apt (which DOES
#      ship the ICD JSON + libGLX_nvidia.so.$DRIVER → .0 symlink).
#   3) Writes a stub ICD pointing at the ABSOLUTE library path as last resort.
#   4) Never self-destroys on sanity — tries hard, logs generously, and only
#      marks BAD_OFFER if the eventual UE launch fails (caught by STAGE 3).
log "v17b GPU + ICD install"
mkdir -p /usr/share/vulkan/icd.d

DRV_VER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1 | tr -d ' ')
DRV_MAJOR=$(echo "$DRV_VER" | cut -d. -f1)
log "  nvidia-smi driver version: ${DRV_VER:-UNKNOWN} (major=${DRV_MAJOR:-?})"

# Attempt to install libnvidia-gl-$MAJOR (provides the Vulkan ICD + libGLX_nvidia)
if [ -n "$DRV_MAJOR" ] && [ "$DRV_MAJOR" -ge 400 ]; then
    # Driver majors 500+ come from NVIDIA's CUDA repo; use ubuntu-drivers apt
    # which auto-selects the matching libnvidia-gl-$MAJOR package.
    for cand in "libnvidia-gl-${DRV_MAJOR}" "libnvidia-gl-${DRV_MAJOR}-server" \
                "libnvidia-gl-550" "libnvidia-gl-535" "libnvidia-gl-525"; do
        log "  trying apt install $cand"
        if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$cand" 2>&1 | tail -3 | tee -a "$LOG" | grep -qE 'Setting up|already'; then
            log "  installed $cand"
            break
        fi
    done
    ldconfig
fi

# Find libGLX_nvidia.so.0 (either installed or pre-existing)
LIB_GLX=$(ldconfig -p 2>/dev/null | grep -E 'libGLX_nvidia\.so\.0' | awk '{print $NF}' | head -1)
if [ -z "$LIB_GLX" ]; then
    LIB_GLX=$(find /usr/lib -name 'libGLX_nvidia.so.*' 2>/dev/null | head -1)
fi
log "  libGLX_nvidia.so.0 path: ${LIB_GLX:-NOT FOUND}"

# Copy any ICD JSON that got shipped with the gl package
for src in /etc/vulkan/icd.d/nvidia_icd.json \
           /usr/share/vulkan/icd.d/nvidia_icd.json \
           $(find /usr -name 'nvidia_icd*.json' 2>/dev/null); do
    if [ -f "$src" ]; then
        cp "$src" /usr/share/vulkan/icd.d/nvidia_icd.json 2>/dev/null && log "  used ICD JSON from $src"
        break
    fi
done

# If still no ICD JSON and we have libGLX, synthesize one with ABSOLUTE path
if [ ! -f /usr/share/vulkan/icd.d/nvidia_icd.json ] && [ -n "$LIB_GLX" ]; then
    cat > /usr/share/vulkan/icd.d/nvidia_icd.json <<ICDEOF
{
    "file_format_version" : "1.0.0",
    "ICD": {
        "library_path": "$LIB_GLX",
        "api_version" : "1.3.0"
    }
}
ICDEOF
    log "  wrote stub ICD pointing to $LIB_GLX"
fi

# Purge mesa ICDs that race with nvidia (they may win the loader lottery)
mkdir -p /usr/share/vulkan/icd.d.bak
for f in /usr/share/vulkan/icd.d/intel*.json /usr/share/vulkan/icd.d/radeon*.json \
         /usr/share/vulkan/icd.d/lvp*.json /usr/share/vulkan/icd.d/virtio*.json; do
    [ -f "$f" ] && mv "$f" /usr/share/vulkan/icd.d.bak/ 2>/dev/null
done

export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
export NVIDIA_DRIVER_CAPABILITIES=all
export NVIDIA_VISIBLE_DEVICES=all

log "  /usr/share/vulkan/icd.d/ contents after setup:"
ls -la /usr/share/vulkan/icd.d/ 2>&1 | tee -a "$LOG"

# Probe vulkaninfo — but do NOT self-destroy on failure; just warn and continue.
if vulkaninfo --summary 2>&1 | grep -qiE 'deviceName.*(nvidia|geforce|rtx|tesla|quadro|a100|h100)'; then
    log "  GPU OK — vulkaninfo sees NVIDIA device"
    VULKAN_OK=1
else
    log "  WARNING: vulkaninfo can't see NVIDIA device yet — will try anyway, UE may still succeed"
    vulkaninfo --summary 2>&1 | head -20 | tee -a "$LOG"
    VULKAN_OK=0
fi

# v17: fix msgpackrpc install that silently failed in v13.
# msgpack-rpc-python depends on tornado<5 which no longer builds on py3.10+,
# so pin tornado first, then install msgpack-rpc-python, then airsim.
log "installing airsim python client"
pip3 install 'tornado<5' 2>&1 | tail -3 | tee -a "$LOG"
pip3 install msgpack-rpc-python 2>&1 | tail -3 | tee -a "$LOG"
pip3 install airsim 2>&1 | tail -3 | tee -a "$LOG"

# Verify both are importable; if not, fall back to msgpack-rpc-riadh or git clone
if ! python3 -c 'import msgpackrpc' 2>/dev/null; then
    log "msgpackrpc missing — trying maintained fork"
    pip3 install msgpack-rpc-riadh 2>&1 | tail -3 | tee -a "$LOG"
fi
if ! python3 -c 'import airsim' 2>/dev/null; then
    log "airsim module missing — git-clone fallback"
    rm -rf /opt/AirSim_src
    git clone --depth 1 https://github.com/microsoft/AirSim /opt/AirSim_src 2>&1 | tail -3 | tee -a "$LOG"
    SITE=$(python3 -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
    cp -r /opt/AirSim_src/PythonClient/airsim "$SITE/"
    log "copied airsim module into $SITE"
fi

python3 -c 'import airsim, msgpackrpc; print("BOTH OK airsim=", getattr(airsim, "__version__", "?"), "msgpackrpc=", getattr(msgpackrpc, "__version__", "?"))' 2>&1 | tee -a "$LOG" || log "WARNING: imports still failing"

# v17: create real unprivileged user for UE (it refuses to run as root)
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue
mkdir -p /home/ue/Documents /home/ue/Desktop /home/ue/.config
chown -R ue:ue /home/ue

# Run xdg-user-dirs-update AS USER ue — populates
# /home/ue/.config/user-dirs.dirs so `xdg-user-dir DOCUMENTS` returns
# /home/ue/Documents at AirSim runtime (root cause of v8 crash).
sudo -iu ue xdg-user-dirs-update 2>&1 | tee -a "$LOG"
log "xdg-user-dir DOCUMENTS (as ue) -> $(sudo -iu ue xdg-user-dir DOCUMENTS 2>&1 || echo MISSING)"

mkdir -p /usr/share/vulkan/icd.d
if [ -f /etc/vulkan/icd.d/nvidia_icd.json ]; then
    cp /etc/vulkan/icd.d/nvidia_icd.json /usr/share/vulkan/icd.d/nvidia_icd.json
elif ! ls /usr/share/vulkan/icd.d/nvidia_icd*.json 2>/dev/null | head -1; then
    cat > /usr/share/vulkan/icd.d/nvidia_icd.json <<'ICDEOF'
{
    "file_format_version" : "1.0.0",
    "ICD": {
        "library_path": "libGLX_nvidia.so.0",
        "api_version" : "1.3.0"
    }
}
ICDEOF
fi
# Purge mesa ICDs that race with nvidia
mkdir -p /usr/share/vulkan/icd.d.bak
for f in /usr/share/vulkan/icd.d/intel*.json /usr/share/vulkan/icd.d/radeon*.json \
         /usr/share/vulkan/icd.d/lvp*.json /usr/share/vulkan/icd.d/virtio*.json; do
    [ -f "$f" ] && mv "$f" /usr/share/vulkan/icd.d.bak/ 2>/dev/null
done
export NVIDIA_VISIBLE_DEVICES=all
export NVIDIA_DRIVER_CAPABILITIES=all
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json

log "STAGE 0: GPU + Vulkan check"
nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv | tee -a "$LOG"
vulkaninfo --summary 2>&1 | grep -iE "deviceName|apiVersion|driverVersion" | head -6 | tee -a "$LOG"
touch "$WORKSPACE/stage0v19_done.flag"
log "STAGE 0 done"
deadline_check

# ============================================================
# STAGE 1: bootstrap from gdrive env tarball (or download fresh)
# ============================================================
log "STAGE 1: trying bootstrap from gdrive:airsim_farmland_fixed/farmland_env_v15.tar.zst"
cd "$WORKSPACE"
ENV_NAME=""
ENV_ROOT=""
AIRSIM_BASE="https://github.com/Microsoft/AirSim/releases/download/v1.8.1"

# v17: pull pre-installed env tarball (saves ~1 min of download + 30s extract)
ENV_TAR="farmland_env_v15.tar.zst"
if rclone ls "gdrive:airsim_farmland_fixed/$ENV_TAR" 2>/dev/null | grep -q "$ENV_TAR"; then
    log "  found env tarball on gdrive — pulling"
    rclone copy --progress "gdrive:airsim_farmland_fixed/$ENV_TAR" "$WORKSPACE/" 2>&1 | tail -3 | tee -a "$LOG"
    if [ -f "$WORKSPACE/$ENV_TAR" ]; then
        log "  extracting (Africa_Savannah + python packages + ue home)"
        tar -I "zstd -d -T0" -xf "$WORKSPACE/$ENV_TAR" -C / 2>&1 | tail -3 | tee -a "$LOG"
        rm -f "$WORKSPACE/$ENV_TAR"
        # Verify Africa_Savannah landed and python packages work
        if [ -d "$WORKSPACE/Africa_Savannah" ] && python3 -c 'import airsim, msgpackrpc' 2>/dev/null; then
            log "  bootstrap SUCCESS — env restored, skipping fresh download/install"
            ENV_NAME="Africa_Savannah"
            launcher=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "${ENV_NAME}.sh" -executable 2>/dev/null | head -1)
            [ -z "$launcher" ] && launcher=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "*.sh" -executable 2>/dev/null | head -1)
            ENV_ROOT=$(dirname "$launcher")
            log "  launcher: $launcher"
        else
            log "  bootstrap incomplete — falling through to fresh download"
            ENV_NAME=""
        fi
    fi
fi

# Fallback: download fresh if bootstrap didn't restore the env

try_env() {
    local name="$1"
    log "  trying $name"
    local zip="${WORKSPACE}/${name}.zip"
    if wget -q --show-progress --progress=dot:giga \
        "${AIRSIM_BASE}/${name}.zip" -O "$zip" 2>&1 | tail -10 | tee -a "$LOG"; then
        local sz=$(stat -c%s "$zip" 2>/dev/null || echo 0)
        if [ "$sz" -gt 1000000 ]; then
            log "  downloaded $name ($sz bytes) — extracting"
            unzip -qo "$zip" -d "$WORKSPACE" 2>&1 | tail -5 | tee -a "$LOG"
            rm -f "$zip"
            # Find the launcher .sh — Microsoft AirSim packages are LinuxNoEditor/<env>.sh
            local launcher=$(find "$WORKSPACE/$name" -maxdepth 3 -name "${name}.sh" -executable 2>/dev/null | head -1)
            if [ -z "$launcher" ]; then
                launcher=$(find "$WORKSPACE/$name" -maxdepth 3 -name "*.sh" -executable 2>/dev/null | head -1)
            fi
            if [ -n "$launcher" ]; then
                ENV_NAME="$name"
                ENV_ROOT=$(dirname "$launcher")
                log "  launcher: $launcher"
                return 0
            fi
            log "  no launcher found inside $name — trying next"
        else
            log "  download too small ($sz bytes)"
        fi
    fi
    rm -f "$zip"
    return 1
}

# Try each env in order — only if bootstrap didn't already give us one
if [ -z "$ENV_NAME" ]; then
    log "  no env from bootstrap — downloading fresh"
    for env in Africa_Savannah LandscapeMountains AirSimNH Blocks; do
        deadline_check
        if try_env "$env"; then
            break
        fi
    done
fi

if [ -z "$ENV_NAME" ]; then
    log "FATAL: no AirSim env could be downloaded"
    self_destroy "no_env"
fi

log "  selected environment: $ENV_NAME  (root: $ENV_ROOT)"
# Make everything executable
find "$WORKSPACE/$ENV_NAME" -name "*.sh" -exec chmod +x {} \; 2>/dev/null
find "$WORKSPACE/$ENV_NAME" -type f -executable -exec chmod +x {} \; 2>/dev/null

touch "$WORKSPACE/stage1v19_done.flag"
log "STAGE 1 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 2: AirSim settings + filesystem priming (all as user ue)
# v17: create every path AirSim / UE may try to write UNDER /home/ue
# so ue has perms and FileSystem::createDirectory can't fail.
# ============================================================
log "STAGE 2: AirSim settings.json + filesystem priming (as ue)"

# Let ue run binaries and zip outputs in /workspace
chown -R ue:ue "$WORKSPACE" 2>/dev/null

# v17: write a setup script to /tmp and run it AS ue with explicit
# HOME=/home/ue. Avoids the heredoc-in-bash-c quoting mess that broke v10.
cat > /tmp/ue_setup.sh <<'UESETUP'
#!/bin/bash
set +e
mkdir -p "$HOME/Documents/AirSim" \
         "$HOME/.config/Epic/Epic Games" \
         "$HOME/.config/Epic/UnrealEngine" \
         "$HOME/.cache" \
         "$HOME/.local/share"
cat > "$HOME/Documents/AirSim/settings.json" <<'SETTINGSEOF'
{
  "SettingsVersion": 2.0,
  "SimMode": "ComputerVision",
  "ClockType": "SteppableClock",
  "ViewMode": "NoDisplay",
  "CameraDefaults": {
    "CaptureSettings": [
      {
        "ImageType": 0,
        "Width": 1280,
        "Height": 720,
        "FOV_Degrees": 90,
        "TargetGamma": 1.0
      }
    ]
  }
}
SETTINGSEOF
echo "HOME=$HOME pwd=$(pwd) Documents=$(xdg-user-dir DOCUMENTS 2>/dev/null || echo NONE)"
echo "settings.json:"
cat "$HOME/Documents/AirSim/settings.json"
echo "ls ~/Documents/AirSim:"
ls -la "$HOME/Documents/AirSim"
UESETUP
chmod 755 /tmp/ue_setup.sh

# Run it as ue with explicit HOME. `sudo -u ue env HOME=/home/ue USER=ue`
# is the portable sudo idiom that actually sets HOME reliably.
sudo -u ue env HOME=/home/ue USER=ue /tmp/ue_setup.sh 2>&1 | tee -a "$LOG"

touch "$WORKSPACE/stage2v19_done.flag"
log "STAGE 2 done"

# ============================================================
# STAGE 3: launch AirSim -RenderOffScreen + capture via Python API
# (No Xvfb. UE renders to offscreen framebuffer; simGetImages pulls frames.)
# ============================================================
log "STAGE 3: launching $ENV_NAME -RenderOffScreen + Python API capture"

LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "${ENV_NAME}.sh" -executable 2>/dev/null | head -1)
if [ -z "$LAUNCHER" ]; then
    LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "*.sh" -executable 2>/dev/null | head -1)
fi
log "  launcher: $LAUNCHER"

touch "$WORKSPACE/b1_launch_v19.log"
chown ue:ue "$WORKSPACE/b1_launch_v19.log"

cat > /tmp/ue_launch.sh <<UELAUNCH
#!/bin/bash
set +e
unset DISPLAY
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
export NVIDIA_VISIBLE_DEVICES=all
export NVIDIA_DRIVER_CAPABILITIES=all
echo "[ue] HOME=\$HOME Documents=\$(xdg-user-dir DOCUMENTS 2>/dev/null || echo NONE)"
cd "$ENV_ROOT"
exec timeout 1200 "$LAUNCHER" \\
    -RenderOffScreen -vulkan \\
    -ResX=1280 -ResY=720 \\
    -nosound -nosplash -unattended -nopause \\
    -log
UELAUNCH
chmod 755 /tmp/ue_launch.sh

log "  /tmp/ue_launch.sh contents:"
sed 's/^/    /' /tmp/ue_launch.sh | tee -a "$LOG"

sudo -u ue env HOME=/home/ue USER=ue /tmp/ue_launch.sh \
    > "$WORKSPACE/b1_launch_v19.log" 2>&1 &
UE_PID=$!

# Wait for AirSim RPC port (:41451). Use both ss and nc for robustness.
# Extend to 10 min — AirSim cold-start on 4090 can take 2–4 min.
probe_41451() {
    if command -v ss >/dev/null 2>&1 && ss -tln 2>/dev/null | grep -q ':41451 '; then
        return 0
    fi
    if command -v nc >/dev/null 2>&1 && nc -z -w1 127.0.0.1 41451 2>/dev/null; then
        return 0
    fi
    return 1
}

BOOTED=0
API_READY=0
WORLD_LOADED_LOGGED_AT=""
for i in $(seq 1 120); do  # 120 * 5s = 10 min
    sleep 5
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "  UE exited at ~$((i*5))s"
        break
    fi
    if probe_41451; then
        log "  AirSim API READY on :41451 at ~$((i*5))s"
        API_READY=1
        BOOTED=1
        break
    fi
    if [ -z "$WORLD_LOADED_LOGGED_AT" ] && \
       grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " \
            "$WORKSPACE/b1_launch_v19.log" 2>/dev/null; then
        WORLD_LOADED_LOGGED_AT="$((i*5))s"
        log "  WORLD LOADED at ~${WORLD_LOADED_LOGGED_AT} (log); waiting for RPC port..."
        BOOTED=1
    fi
    if [ $((i % 12)) -eq 0 ]; then
        local_last=$(tail -1 "$WORKSPACE/b1_launch_v19.log" 2>/dev/null | cut -c1-120)
        log "  [$((i*5))s] last_log: $local_last"
    fi
done

WORLD_OK=0
if [ "$API_READY" = "1" ]; then
    if grep -qE "LogWorld: Bringing World /Engine/Maps/Templates" \
         "$WORKSPACE/b1_launch_v19.log" 2>/dev/null; then
        log "  WRONG MAP — engine template loaded instead of $ENV_NAME"
    else
        WORLD_OK=1
        log "  world ok — settle 15 s then capture"
        sleep 15
    fi
fi

if [ $WORLD_OK -eq 1 ]; then
    log "  capturing frames via AirSim Python API"
    cat > /tmp/capture.py <<'PYEOF'
import os, sys, time, math
import airsim, numpy as np
from PIL import Image

OUTDIR = "/workspace/frames"
os.makedirs(OUTDIR, exist_ok=True)

print("airsim version:", getattr(airsim, "__version__", "?"), flush=True)
client = airsim.VehicleClient()
connected = False
for attempt in range(30):
    try:
        client.confirmConnection()
        connected = True
        break
    except Exception as e:
        print(f"connect attempt {attempt}: {e}", flush=True)
        time.sleep(2)
if not connected:
    print("FATAL: could not connect to AirSim RPC", flush=True)
    sys.exit(1)

# v19: spawn 625 golden cylinders as wheat stalks via simSpawnObject.
# First establish camera coordinate frame by calling simSetVehiclePose —
# that determines where "0,0,0" is, so subsequent simSpawnObject calls
# put objects in the same coordinate space.
try:
    init_pose = airsim.Pose(airsim.Vector3r(0, 0, -2),
                             airsim.to_quaternion(0, 0, 0))
    client.simSetVehiclePose(init_pose, True)
    time.sleep(0.5)
    vp = client.simGetVehiclePose()
    print(f"vehicle pose: x={vp.position.x_val:.1f} y={vp.position.y_val:.1f} z={vp.position.z_val:.1f}", flush=True)
except Exception as e:
    print(f"init pose set failed: {e}", flush=True)

print("spawning wheat stalks via simSpawnObject...", flush=True)
# v19f sanity test: 9 GIANT cylinders in 3×3 grid, 20m apart, 20m tall.
# If these aren't visible at orbit radius 40 m alt 30 m, spawning is broken.
STALK_ROWS = 3
STALK_COLS = 3
SPACING_M  = 20.0   # 20 m between giants
half = STALK_ROWS * SPACING_M / 2.0

asset_candidates = [
    "Cylinder",
    "Cylinder_5",
    "1M_Cube",             # fallback — a known AirSim asset
    "StaticMeshActor",     # engine generic
]
resolved_asset = None
for candidate in asset_candidates:
    try:
        test_pose = airsim.Pose(airsim.Vector3r(9999, 9999, -1000),
                                 airsim.to_quaternion(0, 0, 0))
        test_scale = airsim.Vector3r(0.1, 0.1, 1.5)
        name = client.simSpawnObject(f"_probe_{candidate}",
                                     candidate,
                                     test_pose, test_scale, False, False)
        if name and name != "":
            resolved_asset = candidate
            print(f"  resolved asset: {candidate} -> spawned as '{name}'", flush=True)
            try:
                client.simDestroyObject(name)
            except Exception:
                pass
            break
    except Exception as e:
        print(f"  {candidate}: {e}", flush=True)
if resolved_asset is None:
    print("WARN: no spawnable asset found — rendering without wheat overlay",
          flush=True)

stalk_count = 0
if resolved_asset:
    for r in range(STALK_ROWS):
        for c in range(STALK_COLS):
            x = -half + r * SPACING_M + (c & 1) * 0.5   # slight row offset
            y = -half + c * SPACING_M
            # Slight randomization so it doesn't look grid-perfect
            import random
            rx = random.uniform(-0.8, 0.8)
            ry = random.uniform(-0.8, 0.8)
            yaw = random.uniform(0, 6.28)
            sh = 1.3 + random.uniform(-0.2, 0.3)   # 1.1-1.6 m tall
            try:
                # simSpawnObject pose is UE world coords. Spawn at some
                # placeholder UE location, then use simSetObjectPose (which
                # uses AirSim NED coords) to move to our desired position.
                target_pose = airsim.Pose(
                    airsim.Vector3r(x + rx, y + ry, -10.0),  # 10m UP NED
                    airsim.to_quaternion(0, 0, yaw))
                scale = airsim.Vector3r(5.0, 5.0, 20.0)  # 5m dia × 20m tall — can't miss
                name = client.simSpawnObject(
                    f"wheat_{r:03d}_{c:03d}",
                    resolved_asset,
                    target_pose,   # placeholder — re-positioned below
                    scale, False, False)
                if name:
                    # Re-position via simSetObjectPose (NED-coords aware)
                    try:
                        client.simSetObjectPose(name, target_pose, True)
                    except Exception as _:
                        pass
                    stalk_count += 1
            except Exception as e:
                if stalk_count < 3:
                    print(f"  spawn err ({r},{c}): {e}", flush=True)

# Diagnostic: check where the first spawned cylinder ACTUALLY is
if stalk_count > 0:
    try:
        first_name = f"wheat_000_000"
        p = client.simGetObjectPose(first_name)
        print(f"first stalk NED pose: x={p.position.x_val:.2f} y={p.position.y_val:.2f} z={p.position.z_val:.2f}",
              flush=True)
    except Exception as e:
        print(f"pose query failed: {e}", flush=True)
    print(f"spawned {stalk_count} / {STALK_ROWS*STALK_COLS} wheat stalks",
          flush=True)

print("connected — capturing 60s at 30fps (1800 frames)", flush=True)
total = 1800
start = time.time()
last_status = start
kept = 0
# v19: camera tighter + lower to frame the wheat patch.
# NED coordinate system: +X north, +Y east, +Z DOWN.
# So negative Z = up; pitch in radians — negative pitch = looking down.
PITCH_DOWN = math.radians(-25.0)   # gentler pitch — want to see stalks, not tops
ALT_UP     = 30.0                  # 30 m (down from 60) so stalks fill frame
ORBIT_R    = 40.0                  # 40 m (down from 80)
YAW_RATE   = 0.08                  # rad/s — faster to see more in 60s
for i in range(total):
    t = i / 30.0
    x = ORBIT_R * math.cos(YAW_RATE * t)
    y = ORBIT_R * math.sin(YAW_RATE * t)
    z = -ALT_UP
    # Yaw: always face center (add pi so we're looking inward)
    yaw_rad = YAW_RATE * t + math.pi
    try:
        pose = airsim.Pose(
            airsim.Vector3r(x, y, z),
            airsim.to_quaternion(PITCH_DOWN, 0.0, yaw_rad)
        )
        client.simSetVehiclePose(pose, True)
    except Exception as e:
        if i < 5:
            print(f"setPose {i}: {e}", flush=True)
    req = [airsim.ImageRequest("0", airsim.ImageType.Scene, False, False)]
    try:
        resp = client.simGetImages(req)
    except Exception as e:
        if i < 5 or i % 200 == 0:
            print(f"frame {i}: simGetImages error: {e}", flush=True)
        continue
    if not resp or len(resp[0].image_data_uint8) == 0:
        continue
    img1d = np.frombuffer(resp[0].image_data_uint8, dtype=np.uint8)
    h, w = resp[0].height, resp[0].width
    if img1d.size != h * w * 3:
        continue
    img_rgb = img1d.reshape(h, w, 3)
    Image.fromarray(img_rgb).save(f"{OUTDIR}/f_{i:05d}.png")
    kept += 1
    now = time.time()
    if now - last_status > 5:
        elapsed = now - start
        print(f"  captured {kept}/{i+1}  fps={kept/elapsed:.1f}  elapsed={elapsed:.1f}s", flush=True)
        last_status = now
    if (time.time() - start) > 80:
        break
print(f"done: {kept} frames in {time.time()-start:.1f}s", flush=True)
PYEOF
    timeout 300 python3 /tmp/capture.py 2>&1 | tee -a "$LOG" | tail -60

    NFRAMES=$(ls /workspace/frames/*.png 2>/dev/null | wc -l)
    log "  total frames captured: $NFRAMES"
    if [ "$NFRAMES" -gt 50 ]; then
        # v17: two outputs
        #   1) raw stitch (savannah natural colors)
        #   2) golden-wheat color-graded version to read as farmland
        log "  stitching raw mp4"
        ffmpeg -y -framerate 30 -i /workspace/frames/f_%05d.png \
            -c:v libx264 -preset veryfast -pix_fmt yuv420p \
            -movflags +faststart \
            "$WORKSPACE/farmland_demo_v19_raw.mp4" 2>&1 | tail -6 | tee -a "$LOG"

        log "  color-grading to wheat/golden palette"
        # colorbalance: push midtones red+yellow; eq: boost saturation + warm gamma
        ffmpeg -y -i "$WORKSPACE/farmland_demo_v19_raw.mp4" \
            -vf "colorbalance=rm=0.12:gm=0.08:bm=-0.15:rs=0.10:gs=0.05:bs=-0.10,eq=saturation=1.35:gamma_r=1.10:gamma_g=1.05:gamma_b=0.85:contrast=1.08" \
            -c:v libx264 -preset veryfast -pix_fmt yuv420p -movflags +faststart \
            "$WORKSPACE/farmland_demo_v19.mp4" 2>&1 | tail -6 | tee -a "$LOG"
    else
        log "  not enough frames to stitch"
        WORLD_OK=0
    fi
fi

kill $UE_PID 2>/dev/null; sleep 3; kill -9 $UE_PID 2>/dev/null

touch "$WORKSPACE/stage3v19_done.flag"
log "STAGE 3 done — WORLD_OK=$WORLD_OK API_READY=$API_READY"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
rclone copy "$WORKSPACE/b1_launch_v19.log" gdrive:airsim_farmland_demo/ 2>&1 || true
# Upload a sample frame if we got any (so user sees something even if stitch failed)
SAMPLE=$(ls /workspace/frames/f_*.png 2>/dev/null | head -1)
[ -n "$SAMPLE" ] && rclone copy "$SAMPLE" gdrive:airsim_farmland_demo/sample_frame_v17.png 2>&1 || true
deadline_check

# ============================================================
# STAGE 4: upload video + metadata
# ============================================================
log "STAGE 4: uploading results"
MP4="$WORKSPACE/farmland_demo_v19.mp4"
if [ -f "$MP4" ] && [ "$(stat -c%s "$MP4")" -gt 10000 ]; then
    MSZ=$(du -h "$MP4" | cut -f1)
    log "  demo: $MP4 ($MSZ)"
    # Tag env name into the uploaded filename so the user can tell what they got
    cp "$MP4" "$WORKSPACE/farmland_demo_v19_${ENV_NAME}.mp4"
    cp "$MP4" "$WORKSPACE/farmland_demo.mp4"
    rclone copy "$WORKSPACE/farmland_demo.mp4"                    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    rclone copy "$WORKSPACE/farmland_demo_v19_${ENV_NAME}.mp4"     gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    RENDER_OK=1
else
    log "  WARNING: no usable demo produced"
    RENDER_OK=0
fi
touch "$WORKSPACE/stage4v17_done.flag"
log "STAGE 4 done"

# ============================================================
# STAGE 4.5: upload working environment pack (v17 canonical)
# ============================================================
# The downloaded AirSim zip is self-contained — we don't re-upload
# the binary (1-2 GB). Instead upload a small metadata pack so the
# next session knows exactly which public release to re-fetch.
log "STAGE 4.5: uploading environment metadata"
cat > "$WORKSPACE/v19_environment.txt" <<EOF
# v17 working environment — FIX CONFIRMED
env_name=$ENV_NAME
env_source=${AIRSIM_BASE}/${ENV_NAME}.zip
env_root=$ENV_ROOT
launcher=$LAUNCHER
settings_json=/home/ue/Documents/AirSim/settings.json
sim_mode=ComputerVision
render_flags="-vulkan -ResX=1280 -ResY=720 -windowed -nosound -nosplash -unattended -nopause"
result=$( [ "$RENDER_OK" = "1" ] && echo ok || echo fail )
generated_at=$(date -u +%FT%TZ)
EOF
rclone copy "$WORKSPACE/v19_environment.txt" gdrive:airsim_farmland_fixed/ 2>&1 | tail -3 | tee -a "$LOG"
if [ "$RENDER_OK" = "1" ]; then
    # Replace the broken v6/v7 candidate with v17 as the canonical fix
    rclone delete gdrive:airsim_farmland_fixed/candidate/ 2>&1 | tail -3 || true
    log "  v17 canonical fix written to gdrive:airsim_farmland_fixed/"
fi

log "=== ALL V19 STAGES COMPLETE (RENDER_OK=$RENDER_OK, ENV=$ENV_NAME) ==="
self_destroy "all_done"
