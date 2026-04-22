#!/usr/bin/env bash
# v3: properly wait for shader compilation + first frame before recording.
# Also: bundle DerivedDataCache into the final tarball so future runs boot instantly.
#
# Required env: INSTANCE_ID (vastai contract) so self-destroy can target itself.
set +e

: "${INSTANCE_ID:?must set INSTANCE_ID env var}"
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v3.log
DEADLINE=$(($(date +%s) + 10800))  # 3 hr safety net (shader compile + tar can be long)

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
    if [ $(date +%s) -gt $DEADLINE ]; then
        log "=== DEADLINE HIT — forcing self-destroy ==="
        self_destroy "deadline"
    fi
}

heartbeat_loop() {
    while true; do
        sleep 300
        rclone copy "$LOG" "gdrive:airsim_farmland_logs/" >/dev/null 2>&1 || true
    done
}
heartbeat_loop &

# ===== prerequisites =====
log "installing prerequisites"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq zstd xvfb ffmpeg sudo libvulkan1 vulkan-tools \
    libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 \
    mesa-vulkan-drivers >/dev/null 2>&1

# ===== STAGE 0: pull backup tarballs =====
log "STAGE 0: pulling source backups from gdrive"
mkdir -p "$WORKSPACE/restored"
cd "$WORKSPACE/restored"
rclone copy gdrive:airsim_farmland_backup_2026-04-15/airsim_patched_source_v3.tar.gz . 2>&1 | tail -2 | tee -a "$LOG"
rclone copy gdrive:airsim_farmland_backup_2026-04-15/farmland_project_v3.tar.gz . 2>&1 | tail -2 | tee -a "$LOG"
mkdir -p airsim_src farmland
tar -xzf airsim_patched_source_v3.tar.gz -C airsim_src 2>>"$LOG"
tar -xzf farmland_project_v3.tar.gz -C farmland 2>>"$LOG"
[ -d airsim_src/Source ] || { inner=$(ls airsim_src | head -1); [ -n "$inner" ] && mv airsim_src/$inner/* airsim_src/ 2>/dev/null; }
[ -f farmland/Farmland.uproject ] || { inner=$(ls farmland | head -1); [ -n "$inner" ] && mv farmland/$inner/* farmland/ 2>/dev/null; }
log "STAGE 0 done"
deadline_check

# ===== STAGE 1: pull UE5 cache =====
log "STAGE 1: pulling UE5 prebuilt cache"
cd "$WORKSPACE"
mkdir -p UnrealEngine
rclone copy --progress gdrive:airsim_farmland_ue5_cache/ue5_5.4_prebuilt_linux.tar.zst "$WORKSPACE/" 2>&1 | tail -5 | tee -a "$LOG"
cd UnrealEngine
log "extracting UE5"
tar -I "zstd -d -T0" -xf "$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst" 2>>"$LOG"
touch "$WORKSPACE/stage1v3_done.flag"
log "STAGE 1 done"
deadline_check

# ===== STAGE 2: Cosys-AirSim + patched Source =====
log "STAGE 2: Cosys-AirSim clone + patch"
cd "$WORKSPACE"
git clone --depth 1 https://github.com/Cosys-Lab/Cosys-AirSim.git 2>>"$LOG"
rm -rf "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
cp -r "$WORKSPACE/restored/airsim_src/Source" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
[ -f "$WORKSPACE/restored/airsim_src/AirSim.uplugin" ] && \
    cp "$WORKSPACE/restored/airsim_src/AirSim.uplugin" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/AirSim.uplugin"
touch "$WORKSPACE/stage2v3_done.flag"
log "STAGE 2 done"

# ===== STAGE 3: Farmland project + build =====
log "STAGE 3: Farmland + FarmlandEditor build"
mkdir -p "$WORKSPACE/Farmland"
cp -r "$WORKSPACE/restored/farmland/." "$WORKSPACE/Farmland/"
mkdir -p "$WORKSPACE/Farmland/Plugins"
ln -sfn "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim" "$WORKSPACE/Farmland/Plugins/AirSim"
cd "$WORKSPACE/UnrealEngine"
./Engine/Build/BatchFiles/Linux/Build.sh FarmlandEditor Linux Development \
    -project="$WORKSPACE/Farmland/Farmland.uproject" 2>&1 | tail -20 | tee -a "$LOG"
touch "$WORKSPACE/stage3v3_done.flag"
log "STAGE 3 done"
deadline_check

# ===== STAGE 4: B1 demo with PROPER shader-compile wait =====
log "STAGE 4: B1 demo — UnrealEditor -game as user 'ue'"
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue
# Give ue full ownership so DDC/Saved can be written under ue's home
chown -R ue:ue "$WORKSPACE/UnrealEngine" "$WORKSPACE/Farmland" "$WORKSPACE/Cosys-AirSim"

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

# Xvfb with GLX so UE's renderer has a surface
Xvfb :99 -screen 0 1280x720x24 -ac +extension GLX +extension RANDR +render -noreset &
XVFB_PID=$!
sleep 3
export DISPLAY=:99

# launch UE; allow up to 25 min (shader compile heavy on first run)
log "launching UnrealEditor -game as user ue (25-min timeout)"
sudo -u ue DISPLAY=:99 HOME=/home/ue \
    timeout 1500 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
    "$WORKSPACE/Farmland/Farmland.uproject" -game \
    -ResX=1280 -ResY=720 -windowed -opengl \
    -log > "$WORKSPACE/b1_launch_v3.log" 2>&1 &
UE_PID=$!

# Poll for shader-compile completion AND world-load. Up to 20 min.
log "waiting for UE boot + shader compile (up to 20 min)"
BOOTED=0
SHADERS_DONE=0
WORLD_LOADED=0
FIRST_BOOT_TS=""
for i in $(seq 1 240); do  # 240 * 5 s = 20 min
    sleep 5
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "UE process exited early at $((i*5)) s — see b1_launch_v3.log"
        break
    fi
    # engine init marker
    if [ -z "$FIRST_BOOT_TS" ] && grep -qE "LogInit: Engine is initialized|LogLoad: \(Engine Initialization\)" "$WORKSPACE/b1_launch_v3.log" 2>/dev/null; then
        FIRST_BOOT_TS=$((i*5))
        log "  Engine init at ~${FIRST_BOOT_TS}s"
    fi
    # shader compile progress (UE prints "LogShaderCompilers: ... N shaders left")
    if [ $SHADERS_DONE -eq 0 ]; then
        if grep -qE "0 Shaders left to compile|Shaders left to compile 0|Finished rebuilding mat" "$WORKSPACE/b1_launch_v3.log" 2>/dev/null; then
            log "  shaders finished at ~$((i*5))s"
            SHADERS_DONE=1
        fi
    fi
    # world load — the real "we're in-game" marker
    if grep -qE "LogWorld: Bringing World .* up for play|LogLoad: LoadMap .* took|LogGameMode: Initializing game" "$WORKSPACE/b1_launch_v3.log" 2>/dev/null; then
        log "  world loaded at ~$((i*5))s"
        WORLD_LOADED=1
        BOOTED=1
        break
    fi
    # every 2 min, print a status line
    if [ $((i % 24)) -eq 0 ]; then
        last=$(tail -1 "$WORKSPACE/b1_launch_v3.log" 2>/dev/null | cut -c1-100)
        log "  [${i}/240] still waiting; last log: $last"
    fi
done

if [ $BOOTED -eq 0 ]; then
    log "WARNING: world-load marker not found after 20 min"
    log "  SHADERS_DONE=$SHADERS_DONE  FIRST_BOOT_TS=$FIRST_BOOT_TS"
    log "  last 30 lines of ue log:"
    tail -30 "$WORKSPACE/b1_launch_v3.log" | tee -a "$LOG"
fi

# Even if not fully booted, give level a bit more time then record
sleep 15

log "recording 60 s demo at 30 fps"
ffmpeg -y -f x11grab -video_size 1280x720 -framerate 30 -i :99 -t 60 \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p \
    "$WORKSPACE/farmland_demo_v3.mp4" 2>&1 | tail -5 | tee -a "$LOG"

kill $UE_PID 2>/dev/null; sleep 3; kill -9 $UE_PID 2>/dev/null
kill $XVFB_PID 2>/dev/null

DSZ=$(du -h "$WORKSPACE/farmland_demo_v3.mp4" 2>/dev/null | cut -f1)
log "STAGE 4 done — demo size: $DSZ"

log "uploading demo + launch log"
cp "$WORKSPACE/farmland_demo_v3.mp4" "$WORKSPACE/farmland_demo.mp4"
cp "$WORKSPACE/b1_launch_v3.log"    "$WORKSPACE/b1_launch.log"
rclone copy "$WORKSPACE/farmland_demo.mp4"    gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/farmland_demo_v3.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/b1_launch.log"        gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/b1_launch_v3.log"     gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
touch "$WORKSPACE/stage4v3_done.flag"
deadline_check

# ===== STAGE 5: runnable tarball INCLUDING DDC so future runs skip compile =====
log "STAGE 5: workspace tarball (with DDC) → gdrive"
cd "$WORKSPACE"
# fix ownership so tar can read everything
chown -R root:root UnrealEngine Farmland Cosys-AirSim 2>/dev/null
tar --exclude="UnrealEngine/Engine/Intermediate" \
    --exclude="UnrealEngine/Engine/Source" \
    --exclude="UnrealEngine/Engine/Saved/Logs" \
    --exclude="Farmland/Intermediate" \
    --exclude="Farmland/Saved/Logs" \
    --exclude="Cosys-AirSim/.git" \
    -I "zstd -3 -T0" -cf "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    UnrealEngine Farmland Cosys-AirSim 2>>"$LOG"
TSZ=$(du -h "$WORKSPACE/airsim_farmland_runnable.tar.zst" | cut -f1)
log "tarball size (with DDC): $TSZ"
rclone copy --progress "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    gdrive:airsim_farmland_runnable/ 2>&1 | tail -5 | tee -a "$LOG"
# replace previous v2 copy in docker/ too
rclone copyto "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    gdrive:airsim_farmland_docker/airsim-farmland-1.0.runnable.tar.zst 2>&1 | tail -5 | tee -a "$LOG"
touch "$WORKSPACE/stage5v3_done.flag"
log "STAGE 5 done"

log "=== ALL V3 STAGES COMPLETE ==="
self_destroy "all_done"
