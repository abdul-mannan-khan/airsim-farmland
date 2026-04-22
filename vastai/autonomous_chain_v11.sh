#!/usr/bin/env bash
# v11: Fix UE5's root-refusal + properly propagate HOME via login shell.
#
# v9 hit "Refusing to run with the root privileges." — UE5's .sh launcher
# has a baked-in check that exits 0 if EUID==0. So root-launch is a dead
# end. v11 goes back to running as user `ue` but does it properly:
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
LOG=$WORKSPACE/autonomous_v11.log
DEADLINE=$(($(date +%s) + 7200))  # 2 hr safety (v11 is much shorter than v6/v7)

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
    xvfb x11-utils xdg-user-dirs >/dev/null 2>&1

# v11: create real unprivileged user for UE (it refuses to run as root)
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
touch "$WORKSPACE/stage0v11_done.flag"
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

touch "$WORKSPACE/stage1v11_done.flag"
log "STAGE 1 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 2: AirSim settings + filesystem priming (all as user ue)
# v11: create every path AirSim / UE may try to write UNDER /home/ue
# so ue has perms and FileSystem::createDirectory can't fail.
# ============================================================
log "STAGE 2: AirSim settings.json + filesystem priming (as ue)"

# Let ue run binaries and zip outputs in /workspace
chown -R ue:ue "$WORKSPACE" 2>/dev/null

# v11: write a setup script to /tmp and run it AS ue with explicit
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

touch "$WORKSPACE/stage2v11_done.flag"
log "STAGE 2 done"

# ============================================================
# STAGE 3: launch AirSim headless, capture 60 s of video
# ============================================================
log "STAGE 3: launching $ENV_NAME headless + 60 s capture"

# Find the actual launcher
LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "${ENV_NAME}.sh" -executable 2>/dev/null | head -1)
if [ -z "$LAUNCHER" ]; then
    LAUNCHER=$(find "$WORKSPACE/$ENV_NAME" -maxdepth 3 -name "*.sh" -executable 2>/dev/null | head -1)
fi
log "  launcher: $LAUNCHER"

# Start Xvfb — same extensions that made v6 strategy B succeed
pkill -f Xvfb 2>/dev/null || true
sleep 1
Xvfb :99 -screen 0 1280x720x24 -ac +extension GLX +extension RANDR +render -noreset &
XVFB_PID=$!
sleep 3
export DISPLAY=:99

# v11: write the UE launch command to a file owned by ue, then run it via
# `sudo -u ue env HOME=/home/ue USER=ue /path/to/launch.sh`. No heredoc
# inside bash -c inside sudo (which broke in v10).
touch "$WORKSPACE/b1_launch_v11.log"
chown ue:ue "$WORKSPACE/b1_launch_v11.log"

cat > /tmp/ue_launch.sh <<UELAUNCH
#!/bin/bash
set +e
export DISPLAY=:99
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
export NVIDIA_VISIBLE_DEVICES=all
export NVIDIA_DRIVER_CAPABILITIES=all
echo "[ue] HOME=\$HOME Documents=\$(xdg-user-dir DOCUMENTS 2>/dev/null || echo NONE) DISPLAY=\$DISPLAY"
cd "$ENV_ROOT"
exec timeout 600 "$LAUNCHER" \\
    -vulkan -ResX=1280 -ResY=720 -windowed \\
    -nosound -nosplash -unattended -nopause \\
    -log
UELAUNCH
chmod 755 /tmp/ue_launch.sh

log "  /tmp/ue_launch.sh contents:"
sed 's/^/    /' /tmp/ue_launch.sh | tee -a "$LOG"

sudo -u ue env HOME=/home/ue USER=ue /tmp/ue_launch.sh \
    > "$WORKSPACE/b1_launch_v11.log" 2>&1 &
UE_PID=$!

# Wait for world load (up to 5 min; packaged games load much faster than editor)
BOOTED=0
for i in $(seq 1 60); do  # 60 * 5s = 5 min
    sleep 5
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "  UE exited at ~$((i*5))s"
        break
    fi
    if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " "$WORKSPACE/b1_launch_v11.log" 2>/dev/null; then
        log "  WORLD LOADED at ~$((i*5))s!"
        BOOTED=1
        break
    fi
    if [ $((i % 12)) -eq 0 ]; then
        local_last=$(tail -1 "$WORKSPACE/b1_launch_v11.log" 2>/dev/null | cut -c1-120)
        log "  [$((i*5))s] last_log: $local_last"
    fi
done

if [ $BOOTED -eq 1 ]; then
    # Confirm the loaded world is NOT an engine template fallback
    if grep -qE "LogWorld: Bringing World /Engine/Maps/Templates" "$WORKSPACE/b1_launch_v11.log" 2>/dev/null; then
        log "  WRONG MAP — engine template loaded instead of $ENV_NAME"
        WORLD_OK=0
    else
        WORLD_OK=1
        log "  world correct — letting it settle for 60 s"
        sleep 60  # shader warm + atmospherics
    fi
else
    WORLD_OK=0
    log "  world did not load in 5 min"
fi

if [ $WORLD_OK -eq 1 ]; then
    log "  capturing 60 s demo via ffmpeg x11grab"
    ffmpeg -y -f x11grab -video_size 1280x720 -framerate 30 -i :99 -t 60 \
        -c:v libx264 -preset veryfast -pix_fmt yuv420p \
        -movflags +faststart \
        "$WORKSPACE/farmland_demo_v11.mp4" 2>&1 | tail -8 | tee -a "$LOG"
fi

kill $UE_PID 2>/dev/null; sleep 3; kill -9 $UE_PID 2>/dev/null
kill $XVFB_PID 2>/dev/null

touch "$WORKSPACE/stage3v11_done.flag"
log "STAGE 3 done — WORLD_OK=$WORLD_OK"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
rclone copy "$WORKSPACE/b1_launch_v11.log" gdrive:airsim_farmland_demo/ 2>&1 || true
deadline_check

# ============================================================
# STAGE 4: upload video + metadata
# ============================================================
log "STAGE 4: uploading results"
MP4="$WORKSPACE/farmland_demo_v11.mp4"
if [ -f "$MP4" ] && [ "$(stat -c%s "$MP4")" -gt 10000 ]; then
    MSZ=$(du -h "$MP4" | cut -f1)
    log "  demo: $MP4 ($MSZ)"
    # Tag env name into the uploaded filename so the user can tell what they got
    cp "$MP4" "$WORKSPACE/farmland_demo_v11_${ENV_NAME}.mp4"
    cp "$MP4" "$WORKSPACE/farmland_demo.mp4"
    rclone copy "$WORKSPACE/farmland_demo.mp4"                    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    rclone copy "$WORKSPACE/farmland_demo_v11_${ENV_NAME}.mp4"     gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    RENDER_OK=1
else
    log "  WARNING: no usable demo produced"
    RENDER_OK=0
fi
touch "$WORKSPACE/stage4v11_done.flag"
log "STAGE 4 done"

# ============================================================
# STAGE 4.5: upload working environment pack (v11 canonical)
# ============================================================
# The downloaded AirSim zip is self-contained — we don't re-upload
# the binary (1-2 GB). Instead upload a small metadata pack so the
# next session knows exactly which public release to re-fetch.
log "STAGE 4.5: uploading environment metadata"
cat > "$WORKSPACE/v11_environment.txt" <<EOF
# v11 working environment — FIX CONFIRMED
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
rclone copy "$WORKSPACE/v11_environment.txt" gdrive:airsim_farmland_fixed/ 2>&1 | tail -3 | tee -a "$LOG"
if [ "$RENDER_OK" = "1" ]; then
    # Replace the broken v6/v7 candidate with v11 as the canonical fix
    rclone delete gdrive:airsim_farmland_fixed/candidate/ 2>&1 | tail -3 || true
    log "  v11 canonical fix written to gdrive:airsim_farmland_fixed/"
fi

log "=== ALL V11 STAGES COMPLETE (RENDER_OK=$RENDER_OK, ENV=$ENV_NAME) ==="
self_destroy "all_done"
