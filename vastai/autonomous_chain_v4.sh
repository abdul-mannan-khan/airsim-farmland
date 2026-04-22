#!/usr/bin/env bash
# v4: use UE5's native -RenderOffScreen mode (bypasses Xvfb/GLX entirely).
# UE renders via Vulkan directly on the NVIDIA GPU; frames saved by UE itself.
# Pulls the v3 pre-built tarball from gdrive so no compile step needed.
set +e

: "${INSTANCE_ID:?must set INSTANCE_ID env var}"
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v4.log
DEADLINE=$(($(date +%s) + 7200))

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
    [ $(date +%s) -gt $DEADLINE ] && { log "DEADLINE"; self_destroy "deadline"; }
}

heartbeat_loop() {
    while true; do
        sleep 300
        rclone copy "$LOG" "gdrive:airsim_farmland_logs/" >/dev/null 2>&1 || true
    done
}
heartbeat_loop &

# ===== prereqs =====
log "installing prerequisites"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq zstd ffmpeg sudo libvulkan1 vulkan-tools mesa-vulkan-drivers \
    libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 >/dev/null 2>&1

# sanity: does the instance actually have an NVIDIA Vulkan ICD?
log "Vulkan ICD check:"
ls /usr/share/vulkan/icd.d/ 2>&1 | tee -a "$LOG"
vulkaninfo --summary 2>&1 | grep -E "deviceName|driverName|apiVersion" | head -10 | tee -a "$LOG"
nvidia-smi -L 2>&1 | head -3 | tee -a "$LOG"

# ===== STAGE 1: pull the v3 pre-built runnable tarball from gdrive =====
log "STAGE 1: pulling v3 pre-built runnable tarball (~18 GB)"
cd "$WORKSPACE"
rclone copy --progress \
    gdrive:airsim_farmland_runnable/airsim_farmland_runnable.tar.zst \
    "$WORKSPACE/" 2>&1 | tail -5 | tee -a "$LOG"
log "extracting tarball (~5 min)"
tar -I "zstd -d -T0" -xf "$WORKSPACE/airsim_farmland_runnable.tar.zst" 2>>"$LOG"
ls | tee -a "$LOG"
[ -f "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" ] || \
    { log "UnrealEditor binary missing — tarball corrupt"; self_destroy "bad_tarball"; }
[ -f "$WORKSPACE/Farmland/Farmland.uproject" ] || \
    { log "Farmland.uproject missing"; self_destroy "bad_tarball"; }
touch "$WORKSPACE/stage1v4_done.flag"
log "STAGE 1 done"
deadline_check

# ===== STAGE 2: user setup + AirSim settings =====
log "STAGE 2: setting up user 'ue' and AirSim settings"
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue
chown -R ue:ue "$WORKSPACE/UnrealEngine" "$WORKSPACE/Farmland" "$WORKSPACE/Cosys-AirSim" 2>/dev/null
mkdir -p /home/ue/Documents/AirSim
cat > /home/ue/Documents/AirSim/settings.json << 'SETTINGSEOF'
{
  "SettingsVersion": 2.0,
  "SimMode": "Multirotor",
  "ClockType": "SteppableClock",
  "Vehicles": {
    "Drone1": {
      "VehicleType": "SimpleFlight",
      "Cameras": {
        "front": {
          "CaptureSettings": [{"ImageType":0,"Width":640,"Height":480}],
          "X":0.5,"Y":0,"Z":0.1,"Pitch":0,"Roll":0,"Yaw":0
        }
      }
    }
  }
}
SETTINGSEOF
chown -R ue:ue /home/ue
touch "$WORKSPACE/stage2v4_done.flag"
log "STAGE 2 done"

# ===== STAGE 3: UE -RenderOffScreen + -dumpmovie =====
log "STAGE 3: UE -RenderOffScreen headless render (target: 45s at 30fps = 1350 frames)"

# Clear any previous screenshots
rm -rf "$WORKSPACE/Farmland/Saved/Screenshots" "$WORKSPACE/Farmland/Saved/MovieCaptures" 2>/dev/null
mkdir -p "$WORKSPACE/Farmland/Saved/Screenshots/Linux"
chown -R ue:ue "$WORKSPACE/Farmland/Saved"

# Run UE as user ue with -RenderOffScreen (no Xvfb, no display)
log "launching UnrealEditor -game -RenderOffScreen -dumpmovie (up to 25 min)"
sudo -u ue HOME=/home/ue \
    timeout 1500 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
    "$WORKSPACE/Farmland/Farmland.uproject" -game \
    -RenderOffScreen \
    -ResX=1280 -ResY=720 \
    -BenchmarkSeconds=45 \
    -FrameRate=30 \
    -dumpmovie \
    -NoSound \
    -nothreadedrendering \
    -log > "$WORKSPACE/b1_launch_v4.log" 2>&1 &
UE_PID=$!

# Poll for world load or shader compile completion
log "waiting up to 22 min for UE boot + shader compile + 45s render"
BOOTED=0
for i in $(seq 1 264); do  # 264 * 5 s = 22 min
    sleep 5
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "UE process exited at ~$((i*5))s"
        BOOTED=1
        break
    fi
    if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogBenchmark: " "$WORKSPACE/b1_launch_v4.log" 2>/dev/null; then
        if [ $BOOTED -eq 0 ]; then
            log "  world loaded / benchmark started at ~$((i*5))s — letting UE complete the 45s render"
            BOOTED=1
        fi
    fi
    if [ $((i % 24)) -eq 0 ]; then
        last=$(tail -1 "$WORKSPACE/b1_launch_v4.log" 2>/dev/null | cut -c1-120)
        nframes=$(find "$WORKSPACE/Farmland/Saved/Screenshots" -name "*.png" 2>/dev/null | wc -l)
        log "  [${i}/264] frames_so_far=$nframes  last_log: $last"
    fi
done

kill $UE_PID 2>/dev/null; sleep 3; kill -9 $UE_PID 2>/dev/null

# count captured frames
NFRAMES=$(find "$WORKSPACE/Farmland/Saved/Screenshots" -name "*.png" 2>/dev/null | wc -l)
log "captured frames: $NFRAMES"
ls "$WORKSPACE/Farmland/Saved/Screenshots/" 2>&1 | tee -a "$LOG"
find "$WORKSPACE/Farmland/Saved/Screenshots/" -name "*.png" 2>/dev/null | head -5 | tee -a "$LOG"

if [ "$NFRAMES" -gt 0 ]; then
    # find the directory with the PNGs
    FRAMEDIR=$(find "$WORKSPACE/Farmland/Saved/Screenshots" -name "*.png" 2>/dev/null | head -1 | xargs dirname)
    log "framedir: $FRAMEDIR"
    cd "$FRAMEDIR"
    # create mp4 from PNG sequence
    ffmpeg -y -framerate 30 -pattern_type glob -i "*.png" \
        -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p \
        "$WORKSPACE/farmland_demo_v4.mp4" 2>&1 | tail -10 | tee -a "$LOG"
    DSZ=$(du -h "$WORKSPACE/farmland_demo_v4.mp4" 2>/dev/null | cut -f1)
    log "mp4 size: $DSZ"
else
    log "NO FRAMES captured — -RenderOffScreen may not have worked; falling back to skip"
    # still upload the log for diagnosis
fi

touch "$WORKSPACE/stage3v4_done.flag"
deadline_check

# ===== STAGE 4: upload results =====
log "STAGE 4: uploading demo + logs (replacing gdrive contents)"
if [ -f "$WORKSPACE/farmland_demo_v4.mp4" ]; then
    cp "$WORKSPACE/farmland_demo_v4.mp4" "$WORKSPACE/farmland_demo.mp4"
    rclone copy "$WORKSPACE/farmland_demo.mp4"    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    rclone copy "$WORKSPACE/farmland_demo_v4.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
fi
cp "$WORKSPACE/b1_launch_v4.log" "$WORKSPACE/b1_launch.log"
rclone copy "$WORKSPACE/b1_launch.log"    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/b1_launch_v4.log" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
log "STAGE 4 done"

log "=== ALL V4 STAGES COMPLETE ==="
self_destroy "all_done"
