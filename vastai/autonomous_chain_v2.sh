#!/usr/bin/env bash
# v2: pull UE5 from cache (not rebuild), run UnrealEditor as non-root,
# skip docker, ship workspace tarball instead. ~1 hr total budget.
#
# Required env: INSTANCE_ID (vastai contract) so self-destroy can target itself.
set +e

: "${INSTANCE_ID:?must set INSTANCE_ID env var}"
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v2.log
DEADLINE=$(($(date +%s) + 7200))  # 2 hr hard limit (safety net; expect ~1 hr)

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
log "installing prerequisites (zstd, xvfb, ffmpeg, sudo, vulkan)"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq zstd xvfb ffmpeg sudo libvulkan1 libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 >/dev/null 2>&1

# ===== STAGE 0: restore backup tarballs from gdrive =====
log "STAGE 0: pulling source backups from gdrive"
mkdir -p "$WORKSPACE/restored"
cd "$WORKSPACE/restored"
rclone copy gdrive:airsim_farmland_backup_2026-04-15/airsim_patched_source_v3.tar.gz . 2>&1 | tail -2 | tee -a "$LOG"
rclone copy gdrive:airsim_farmland_backup_2026-04-15/farmland_project_v3.tar.gz . 2>&1 | tail -2 | tee -a "$LOG"
mkdir -p airsim_src farmland
tar -xzf airsim_patched_source_v3.tar.gz -C airsim_src 2>>"$LOG"
tar -xzf farmland_project_v3.tar.gz -C farmland 2>>"$LOG"
# Sanity check: the tars may have inner top-level folders
[ -d airsim_src/Source ] || { inner=$(ls airsim_src | head -1); [ -n "$inner" ] && mv airsim_src/$inner/* airsim_src/ 2>/dev/null; }
[ -f farmland/Farmland.uproject ] || { inner=$(ls farmland | head -1); [ -n "$inner" ] && mv farmland/$inner/* farmland/ 2>/dev/null; }
ls airsim_src | tee -a "$LOG"
ls farmland | tee -a "$LOG"
touch "$WORKSPACE/stage0v2_done.flag"
log "STAGE 0 done"
deadline_check

# ===== STAGE 1: pull UE5 cache from gdrive =====
log "STAGE 1: pulling UE5 prebuilt cache (~15 min)"
cd "$WORKSPACE"
mkdir -p UnrealEngine
rclone copy --progress gdrive:airsim_farmland_ue5_cache/ue5_5.4_prebuilt_linux.tar.zst "$WORKSPACE/" 2>&1 | tail -5 | tee -a "$LOG"
cd UnrealEngine
log "extracting UE5 (~5 min)"
tar -I "zstd -d -T0" -xf "$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst" 2>>"$LOG"
du -sh "$WORKSPACE/UnrealEngine" | tee -a "$LOG"
touch "$WORKSPACE/stage1v2_done.flag"
log "STAGE 1 done"
deadline_check

# ===== STAGE 2: Cosys-AirSim clone + patched Source =====
log "STAGE 2: Cosys-AirSim clone + patched Source drop-in"
cd "$WORKSPACE"
git clone --depth 1 https://github.com/Cosys-Lab/Cosys-AirSim.git 2>>"$LOG"
rm -rf "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
cp -r "$WORKSPACE/restored/airsim_src/Source" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
[ -f "$WORKSPACE/restored/airsim_src/AirSim.uplugin" ] && \
    cp "$WORKSPACE/restored/airsim_src/AirSim.uplugin" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/AirSim.uplugin"
touch "$WORKSPACE/stage2v2_done.flag"
log "STAGE 2 done"

# ===== STAGE 3: Farmland project + build FarmlandEditor =====
log "STAGE 3: Farmland project + FarmlandEditor build"
mkdir -p "$WORKSPACE/Farmland"
cp -r "$WORKSPACE/restored/farmland/." "$WORKSPACE/Farmland/"
mkdir -p "$WORKSPACE/Farmland/Plugins"
ln -sfn "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim" "$WORKSPACE/Farmland/Plugins/AirSim"
cd "$WORKSPACE/UnrealEngine"
./Engine/Build/BatchFiles/Linux/Build.sh FarmlandEditor Linux Development \
    -project="$WORKSPACE/Farmland/Farmland.uproject" 2>&1 | tail -30 | tee -a "$LOG"
touch "$WORKSPACE/stage3v2_done.flag"
log "STAGE 3 done"
deadline_check

# ===== STAGE 4: B1 demo as non-root user =====
log "STAGE 4: B1 demo — UnrealEditor -game as user 'ue'"
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue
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
chown -R ue:ue /home/ue/Documents

# Xvfb
Xvfb :99 -screen 0 1280x720x24 -ac +extension GLX +render -noreset &
XVFB_PID=$!
sleep 3
export DISPLAY=:99

# Launch UE as user ue
log "launching UnrealEditor -game as user ue (5-min timeout)"
sudo -u ue DISPLAY=:99 HOME=/home/ue \
    timeout 300 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
    "$WORKSPACE/Farmland/Farmland.uproject" -game \
    -ResX=1280 -ResY=720 -windowed -opengl \
    -log > "$WORKSPACE/b1_launch_v2.log" 2>&1 &
UE_PID=$!

# Wait for UE to actually boot — poll the log for a reliable marker
log "waiting up to 180 s for UE to finish loading"
BOOTED=0
for i in $(seq 1 36); do
    sleep 5
    if grep -qE "LogInit: Engine is initialized|LogLoad: \(Engine Initialization\)|LogWorld: Bringing World" "$WORKSPACE/b1_launch_v2.log" 2>/dev/null; then
        log "UE boot detected at ~$((i*5)) s"
        BOOTED=1
        break
    fi
    # also bail if UE died already
    if ! kill -0 $UE_PID 2>/dev/null; then
        log "UE process died before boot — see b1_launch_v2.log"
        break
    fi
done
[ $BOOTED -eq 0 ] && log "WARNING: UE didn't print boot marker; recording anyway"

# extra 10 s for level to finish streaming
sleep 10

# record 45 s demo
log "recording 45 s demo at 30 fps"
ffmpeg -y -f x11grab -video_size 1280x720 -framerate 30 -i :99 -t 45 \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p \
    "$WORKSPACE/farmland_demo_v2.mp4" 2>&1 | tail -8 | tee -a "$LOG"

kill $UE_PID 2>/dev/null; sleep 2; kill -9 $UE_PID 2>/dev/null
kill $XVFB_PID 2>/dev/null

DSZ=$(du -h "$WORKSPACE/farmland_demo_v2.mp4" 2>/dev/null | cut -f1)
log "STAGE 4 done — demo size: $DSZ"

log "uploading demo + launch log (REPLACING old broken versions)"
# overwrite the bogus v1 mp4 (48KB black screen) with the real one
cp "$WORKSPACE/farmland_demo_v2.mp4" "$WORKSPACE/farmland_demo.mp4"
rclone copy "$WORKSPACE/farmland_demo.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/farmland_demo_v2.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
cp "$WORKSPACE/b1_launch_v2.log" "$WORKSPACE/b1_launch.log"
rclone copy "$WORKSPACE/b1_launch.log" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/b1_launch_v2.log" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
touch "$WORKSPACE/stage4v2_done.flag"
deadline_check

# ===== STAGE 5: runnable-workspace tarball (replaces docker) =====
log "STAGE 5: workspace tarball → gdrive"
cd "$WORKSPACE"
tar --exclude="UnrealEngine/Engine/Intermediate" \
    --exclude="UnrealEngine/Engine/DerivedDataCache" \
    --exclude="UnrealEngine/Engine/Saved" \
    --exclude="UnrealEngine/Engine/Source" \
    --exclude="Farmland/Intermediate" \
    --exclude="Farmland/DerivedDataCache" \
    --exclude="Farmland/Saved" \
    --exclude="Cosys-AirSim/.git" \
    -I "zstd -3 -T0" -cf "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    UnrealEngine Farmland Cosys-AirSim 2>>"$LOG"
TSZ=$(du -h "$WORKSPACE/airsim_farmland_runnable.tar.zst" | cut -f1)
log "tarball size: $TSZ"
rclone copy --progress "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    gdrive:airsim_farmland_runnable/ 2>&1 | tail -5 | tee -a "$LOG"
# also drop a working tarball into airsim_farmland_docker/ to replace the 13B stub
log "replacing broken docker stub in gdrive with same tarball"
rclone delete gdrive:airsim_farmland_docker/airsim-farmland-1.0.docker.tar.zst 2>&1 | tail -3 | tee -a "$LOG"
rclone copyto "$WORKSPACE/airsim_farmland_runnable.tar.zst" \
    gdrive:airsim_farmland_docker/airsim-farmland-1.0.runnable.tar.zst 2>&1 | tail -5 | tee -a "$LOG"
touch "$WORKSPACE/stage5v2_done.flag"
log "STAGE 5 done"

# ===== all done =====
log "=== ALL V2 STAGES COMPLETE ==="
self_destroy "all_done"
