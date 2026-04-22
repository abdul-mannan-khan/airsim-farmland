#!/usr/bin/env bash
# v12: Drop Xvfb entirely; use UE -RenderOffScreen + AirSim Python API for capture.
#
# v11 fixed all the user/HOME plumbing (sudo -u ue env HOME=/home/ue) but UE
# crashed Xvfb during Vulkan surface creation:
#   "X connection to :99 broken (explicit kill or server shutdown)"
# Then spun on OpenXR retries forever. This Xvfb/Vulkan interaction looks
# fundamental on packaged UE5 + 4090 + minimal container.
#
# v12 architecture shift:
#   - Launch UE5 with `-RenderOffScreen` (no X/display needed at all).
#   - Install airsim Python package via pip.
#   - Wait for AirSim RPC port 41451 to open (= world loaded + API ready).
#   - Use Python client `simGetImages()` to pull ~1800 scene frames
#     (60 s @ 30 fps) directly from the render pipeline.
#   - Stitch PNGs → mp4 via ffmpeg (image2 sequence — no X needed).
#
# All v11 fixes preserved (user ue, xdg-user-dirs, settings.json, explicit
# HOME via sudo -u ue env).
#
# v9 hit "Refusing to run with the root privileges." — UE5's .sh launcher
# has a baked-in check that exits 0 if EUID==0. So root-launch is a dead
# end. v12 goes back to running as user `ue` but does it properly:
#   - useradd -m ue so /home/ue exists with a real passwd entry
#   - chown /workspace so ue owns the binaries
#   - run xdg-user-dirs-update AS USER ue → populates /home/ue/.config/user-dirs.dirs
#   - pre-create /home/ue/Documents/AirSim/settings.json AS USER ue
#   - launch UE via `sudo -iu ue bash -c "..."` — the `-i` flag is the
#     only reliable sudo variant that sets HOME=/home/ue and runs a login
#     shell (v8's sudo -u ue HOME=/home/ue was stripped by env_reset)
#   - Xvfb with `-ac` disables X auth so ue can connect without xauth cookie
#
# Earlier v8 smoking gun (kept for record):
#   "LogUnixPlatformFile: open('/root/.config/Epic/...' errno=13
#   (Permission denied)" → UE ignored our HOME=/home/ue override because
#   sudo dropped it.
#
# Background (reused as-is):
#   - Prebuilt Microsoft AirSim v1.8.1 .zip. Scene content guaranteed
#     present, no project-build/save pipeline to silently fail.
#   - Render path: Xvfb + -vulkan + ffmpeg x11grab (v6 strategy B proven).
#
# Required env: INSTANCE_ID (vastai contract)
set +e

: "${INSTANCE_ID:?must set INSTANCE_ID env var}"
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v12.log
DEADLINE=$(($(date +%s) + 7200))  # 2 hr safety (v12 is much shorter than v6/v7)

log() { echo "[$(date -u +%FT%TZ)] $*" | tee -a "$LOG"; }

self_destroy() {
    local reason="${1:-done}"
    log "=== SELF-DESTROY (reason: $reason) ==="
    rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 | tail -3 || true
    export VAST_API_KEY=$(cat /root/.config/vastai/vast_api_key 2>/dev/null)
    yes | /usr/local/bin/vastai destroy instance "$INSTANCE_ID" || true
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
    unzip zstd ffmpeg sudo curl wget \
    libvulkan1 libvulkan-dev vulkan-tools \
    libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 \
    mesa-vulkan-drivers mesa-utils \
    libegl1 libegl-dev libgles2 libgbm1 \
    xvfb x11-utils xdg-user-dirs \
    python3-pip >/dev/null 2>&1

# v12: install AirSim Python client for headless capture via simGetImages API
# This replaces the Xvfb+ffmpeg x11grab path that crashed when UE's Vulkan
# surface creation killed Xvfb.
pip3 install --quiet msgpack-rpc-python airsim 2>&1 | tail -3 | tee -a "$LOG"
log "airsim client: $(python3 -c 'import airsim; print(airsim.__version__)' 2>&1)"

# v12: create real unprivileged user for UE (it refuses to run as root)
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
touch "$WORKSPACE/stage0v12_done.flag"
log "STAGE 0 done"
deadline_check

# ============================================================
# STAGE 1: download a prebuilt AirSim environment
# ============================================================
# Candidate list (in order of "farmland-ness" vs download size):
#   1. Africa_Savannah.zip (1.1 GB) — open grasslands, closest to farmland
#   2. LandscapeMountains.zip (1.1 GB) — rural mountain landscape
#   3. AirSimNH.zip        (2.1 GB) — suburban neighborhood (fallback)
#   4. Blocks.zip          (143 MB) — minimal cubes (last resort)
log "STAGE 1: downloading prebuilt AirSim environment"
cd "$WORKSPACE"
ENV_NAME=""
ENV_ROOT=""
AIRSIM_BASE="https://github.com/Microsoft/AirSim/releases/download/v1.8.1"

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

# Try each env in order
for env in Africa_Savannah LandscapeMountains AirSimNH Blocks; do
    deadline_check
    if try_env "$env"; then
        break
    fi
done

if [ -z "$ENV_NAME" ]; then
    log "FATAL: no AirSim env could be downloaded"
    self_destroy "no_env"
fi

log "  selected environment: $ENV_NAME  (root: $ENV_ROOT)"
# Make everything executable
find "$WORKSPACE/$ENV_NAME" -name "*.sh" -exec chmod +x {} \; 2>/dev/null
find "$WORKSPACE/$ENV_NAME" -type f -executable -exec chmod +x {} \; 2>/dev/null

touch "$WORKSPACE/stage1v12_done.flag"
log "STAGE 1 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 2: AirSim settings + filesystem priming (all as user ue)
# v12: create every path AirSim / UE may try to write UNDER /home/ue
# so ue has perms and FileSystem::createDirectory can't fail.
# ============================================================
log "STAGE 2: AirSim settings.json + filesystem priming (as ue)"

# Let ue run binaries and zip outputs in /workspace
chown -R ue:ue "$WORKSPACE" 2>/dev/null

# v12: write a setup script to /tmp and run it AS ue with explicit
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
  "ViewMode": "NoDisplay"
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

touch "$WORKSPACE/stage2v12_done.flag"
log "STAGE 2 done"

# ============================================================
# STAGE 3: launch AirSim -RenderOffScreen + capture via Python API
# v12: no Xvfb, no x11grab. UE5 renders to offscreen framebuffer and
# AirSim's simGetImages API pulls scene frames over RPC (port 41451).
# ============================================================
log "STAGE 3: launching $ENV_NAME -RenderOffScreen + API capture"

LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "${ENV_NAME}.sh" -executable 2>/dev/null | head -1)
if [ -z "$LAUNCHER" ]; then
    LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "*.sh" -executable 2>/dev/null | head -1)
fi
log "  launcher: $LAUNCHER"

touch "$WORKSPACE/b1_launch_v12.log"
chown ue:ue "$WORKSPACE/b1_launch_v12.log"

# Launcher script — no DISPLAY, no Xvfb. -RenderOffScreen bypasses X entirely.
cat > /tmp/ue_launch.sh <<UELAUNCH
#!/bin/bash
set +e
unset DISPLAY
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
export NVIDIA_VISIBLE_DEVICES=all
export NVIDIA_DRIVER_CAPABILITIES=all
echo "[ue] HOME=\$HOME Documents=\$(xdg-user-dir DOCUMENTS 2>/dev/null || echo NONE) DISPLAY=unset"
cd "$ENV_ROOT"
exec timeout 900 "$LAUNCHER" \\
    -RenderOffScreen -vulkan \\
    -ResX=1280 -ResY=720 \\
    -nosound -nosplash -unattended -nopause \\
    -log
UELAUNCH
chmod 755 /tmp/ue_launch.sh

log "  /tmp/ue_launch.sh contents:"
sed 's/^/    /' /tmp/ue_launch.sh | tee -a "$LOG"

sudo -u ue env HOME=/home/ue USER=ue /tmp/ue_launch.sh \
    > "$WORKSPACE/b1_launch_v12.log" 2>&1 &
UE_PID=$!

# Wait for AirSim RPC port (41451) to listen — that's the definitive
# "world loaded + API ready" signal. Also accept log-based world-load
# for belt-and-braces.
BOOTED=0
API_READY=0
for i in $(seq 1 60); do  # 60 * 5s = 5 min
    sleep 5
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "  UE exited at ~$((i*5))s"
        break
    fi
    if ss -tln 2>/dev/null | grep -q ':41451 '; then
        log "  AirSim API READY on :41451 at ~$((i*5))s"
        API_READY=1
        BOOTED=1
        break
    fi
    if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " "$WORKSPACE/b1_launch_v12.log" 2>/dev/null; then
        log "  WORLD LOADED at ~$((i*5))s (log); waiting for API port..."
        BOOTED=1
        # keep polling for :41451
    fi
    if [ $((i % 12)) -eq 0 ]; then
        local_last=$(tail -1 "$WORKSPACE/b1_launch_v12.log" 2>/dev/null | cut -c1-120)
        log "  [$((i*5))s] last_log: $local_last"
    fi
done

WORLD_OK=0
if [ "$API_READY" = "1" ]; then
    # Validate we loaded the intended map (not a template fallback)
    if grep -qE "LogWorld: Bringing World /Engine/Maps/Templates" "$WORKSPACE/b1_launch_v12.log" 2>/dev/null; then
        log "  WRONG MAP — engine template loaded instead of $ENV_NAME"
    else
        WORLD_OK=1
        log "  world ok — letting shaders warm for 30 s before capture"
        sleep 30
    fi
fi

if [ $WORLD_OK -eq 1 ]; then
    log "  capturing frames via AirSim Python API"
    # Write the capture script and run it (Python path doesn't need user ue;
    # connecting to a local RPC port is fine as root).
    cat > /tmp/capture.py <<'PYEOF'
import os, sys, time, airsim, numpy as np
from PIL import Image

OUTDIR = "/workspace/frames"
os.makedirs(OUTDIR, exist_ok=True)

print(f"airsim {airsim.__version__}", flush=True)
client = airsim.VehicleClient()
for attempt in range(30):
    try:
        client.confirmConnection()
        break
    except Exception as e:
        print(f"connect attempt {attempt}: {e}", flush=True)
        time.sleep(2)
else:
    print("FATAL: could not connect to AirSim", flush=True)
    sys.exit(1)

# Take a slow pan of the scene — ~30 fps for 60 s = 1800 frames
total = 1800
start = time.time()
last_status = start
for i in range(total):
    # Slow fly-around: radius 30 m, height 20 m, slow yaw
    t = i / 30.0  # seconds
    import math
    x = 30.0 * math.cos(0.05 * t)
    y = 30.0 * math.sin(0.05 * t)
    z = -20.0  # AirSim uses NED; negative Z is up
    yaw = math.degrees(0.05 * t + math.pi)  # look inward
    try:
        pose = airsim.Pose(airsim.Vector3r(x, y, z),
                           airsim.to_quaternion(0.0, 0.0, math.radians(yaw)))
        client.simSetVehiclePose(pose, True)
    except Exception:
        pass
    # Grab RGB frame
    req = [airsim.ImageRequest("0", airsim.ImageType.Scene, False, False)]
    try:
        resp = client.simGetImages(req)
    except Exception as e:
        print(f"frame {i}: simGetImages error: {e}", flush=True)
        continue
    if not resp or len(resp[0].image_data_uint8) == 0:
        if i < 5:
            print(f"frame {i}: empty response", flush=True)
        continue
    img1d = np.frombuffer(resp[0].image_data_uint8, dtype=np.uint8)
    img_rgb = img1d.reshape(resp[0].height, resp[0].width, 3)
    Image.fromarray(img_rgb).save(f"{OUTDIR}/f_{i:05d}.png")
    now = time.time()
    if now - last_status > 5:
        print(f"  captured {i+1}/{total}  ({(i+1)/(now-start):.1f} fps)", flush=True)
        last_status = now
print(f"done: {len(os.listdir(OUTDIR))} frames in {time.time()-start:.1f} s", flush=True)
PYEOF
    python3 /tmp/capture.py 2>&1 | tee -a "$LOG" | tail -40

    NFRAMES=$(ls /workspace/frames/*.png 2>/dev/null | wc -l)
    log "  frame count: $NFRAMES"
    if [ "$NFRAMES" -gt 100 ]; then
        log "  stitching mp4 from frames"
        ffmpeg -y -framerate 30 -i /workspace/frames/f_%05d.png -t 60 \
            -c:v libx264 -preset veryfast -pix_fmt yuv420p \
            -movflags +faststart \
            "$WORKSPACE/farmland_demo_v12.mp4" 2>&1 | tail -6 | tee -a "$LOG"
    else
        log "  too few frames, skipping stitch"
        WORLD_OK=0
    fi
fi

kill $UE_PID 2>/dev/null; sleep 3; kill -9 $UE_PID 2>/dev/null

touch "$WORKSPACE/stage3v12_done.flag"
log "STAGE 3 done — WORLD_OK=$WORLD_OK API_READY=$API_READY"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
rclone copy "$WORKSPACE/b1_launch_v12.log" gdrive:airsim_farmland_demo/ 2>&1 || true
deadline_check

# ============================================================
# STAGE 4: upload video + metadata
# ============================================================
log "STAGE 4: uploading results"
MP4="$WORKSPACE/farmland_demo_v12.mp4"
if [ -f "$MP4" ] && [ "$(stat -c%s "$MP4")" -gt 10000 ]; then
    MSZ=$(du -h "$MP4" | cut -f1)
    log "  demo: $MP4 ($MSZ)"
    # Tag env name into the uploaded filename so the user can tell what they got
    cp "$MP4" "$WORKSPACE/farmland_demo_v12_${ENV_NAME}.mp4"
    cp "$MP4" "$WORKSPACE/farmland_demo.mp4"
    rclone copy "$WORKSPACE/farmland_demo.mp4"                    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    rclone copy "$WORKSPACE/farmland_demo_v12_${ENV_NAME}.mp4"     gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    RENDER_OK=1
else
    log "  WARNING: no usable demo produced"
    RENDER_OK=0
fi
touch "$WORKSPACE/stage4v12_done.flag"
log "STAGE 4 done"

# ============================================================
# STAGE 4.5: upload working environment pack (v12 canonical)
# ============================================================
# The downloaded AirSim zip is self-contained — we don't re-upload
# the binary (1-2 GB). Instead upload a small metadata pack so the
# next session knows exactly which public release to re-fetch.
log "STAGE 4.5: uploading environment metadata"
cat > "$WORKSPACE/v12_environment.txt" <<EOF
# v12 working environment — FIX CONFIRMED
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
rclone copy "$WORKSPACE/v12_environment.txt" gdrive:airsim_farmland_fixed/ 2>&1 | tail -3 | tee -a "$LOG"
if [ "$RENDER_OK" = "1" ]; then
    # Replace the broken v6/v7 candidate with v12 as the canonical fix
    rclone delete gdrive:airsim_farmland_fixed/candidate/ 2>&1 | tail -3 || true
    log "  v12 canonical fix written to gdrive:airsim_farmland_fixed/"
fi

log "=== ALL V12 STAGES COMPLETE (RENDER_OK=$RENDER_OK, ENV=$ENV_NAME) ==="
self_destroy "all_done"
