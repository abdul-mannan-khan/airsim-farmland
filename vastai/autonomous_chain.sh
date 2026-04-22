#!/usr/bin/env bash
# Autonomous pipeline: UE5 snapshot → plugin patch → farmland build → B1 demo → docker → gdrive → self-destroy
# Runs UNATTENDED after user shuts down local PC. Heartbeats log to gdrive every 5 min.
set +e  # never fail, just move to next step

INSTANCE_ID=35014840
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous.log
DEADLINE=$(($(date +%s) + 28800))  # 8 hr hard limit from now

log() { echo "[$(date -u +%FT%TZ)] $*" | tee -a "$LOG"; }

deadline_check() {
    if [ $(date +%s) -gt $DEADLINE ]; then
        log "=== DEADLINE HIT (8hr) — forcing self-destroy ==="
        self_destroy "deadline"
    fi
}

self_destroy() {
    local reason="${1:-done}"
    log "=== SELF-DESTROY (reason: $reason) ==="
    # final log upload
    rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 | tail -3 || true
    rclone copy "$WORKSPACE/01_build.log" "gdrive:airsim_farmland_logs/" 2>&1 | tail -3 || true
    export VAST_API_KEY=$(cat /root/.config/vastai/vast_api_key)
    /usr/local/bin/vastai destroy instance "$INSTANCE_ID" || true
    exit 0
}

heartbeat_loop() {
    while true; do
        sleep 300
        rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 >/dev/null || true
    done
}

# start heartbeat
heartbeat_loop &
HEARTBEAT_PID=$!

# ===== STAGE 1: wait for UE5 build =====
log "STAGE 1: waiting for step 01 (UE5 build) to finish"
while [ ! -f "$WORKSPACE/01_done.flag" ]; do
    sleep 60
    deadline_check
done
EXIT01=$(grep -oP "EXIT=\K\d+" "$WORKSPACE/01_done.flag" || echo "?")
log "step 01 exited with: $EXIT01"
[ "$EXIT01" = "0" ] || { log "UE5 build FAILED — destroying"; self_destroy "ue5_build_failed"; }

# ===== STAGE 2: snapshot UE5 to gdrive =====
log "STAGE 2: snapshot UE5 → gdrive cache"
apt-get install -y zstd >/dev/null 2>&1
cd "$WORKSPACE/UnrealEngine"
tar --exclude="Engine/Intermediate/Build" --exclude=".git" \
    --exclude="Engine/DerivedDataCache" --exclude="Engine/Saved" \
    -I "zstd -6 -T0" -cf "$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst" \
    Engine Setup.sh GenerateProjectFiles.sh 2>>"$LOG"
SZ=$(du -h "$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst" | cut -f1)
log "UE5 snapshot size: $SZ"
rclone copy --progress "$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst" \
    gdrive:airsim_farmland_ue5_cache/ 2>&1 | tail -3 | tee -a "$LOG"
touch "$WORKSPACE/stage2_done.flag"
log "STAGE 2 done"
deadline_check

# ===== STAGE 3: clone Cosys-AirSim + drop in patched Source =====
log "STAGE 3: Cosys-AirSim clone + patch"
cd "$WORKSPACE"
git clone --depth 1 https://github.com/Cosys-Lab/Cosys-AirSim.git 2>>"$LOG"
rm -rf "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
cp -r "$WORKSPACE/restored/airsim_src/Source" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/Source"
cp "$WORKSPACE/restored/airsim_src/AirSim.uplugin" "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim/AirSim.uplugin"
touch "$WORKSPACE/stage3_done.flag"
log "STAGE 3 done"

# ===== STAGE 4: restore Farmland project + link AirSim plugin =====
log "STAGE 4: Farmland project + plugin link"
mkdir -p "$WORKSPACE/Farmland"
cp -r "$WORKSPACE/restored/farmland/." "$WORKSPACE/Farmland/"
mkdir -p "$WORKSPACE/Farmland/Plugins"
ln -sfn "$WORKSPACE/Cosys-AirSim/Unreal/Plugins/AirSim" "$WORKSPACE/Farmland/Plugins/AirSim"
# compile editor target
cd "$WORKSPACE/UnrealEngine"
./Engine/Build/BatchFiles/Linux/Build.sh FarmlandEditor Linux Development \
    -project="$WORKSPACE/Farmland/Farmland.uproject" 2>&1 | tee -a "$LOG"
touch "$WORKSPACE/stage4_done.flag"
log "STAGE 4 done"
deadline_check

# ===== STAGE 5: B1 strategy — launch UnrealEditor -game + record =====
log "STAGE 5: B1 — UnrealEditor -game + capture demo"
# start Xvfb for headless rendering
apt-get install -y xvfb ffmpeg >/dev/null 2>&1
Xvfb :99 -screen 0 1920x1080x24 &
export DISPLAY=:99
# launch AirSim binary in background (note: settings.json from kfupm_ws pattern)
mkdir -p /root/Documents/AirSim
cat > /root/Documents/AirSim/settings.json << "SETTINGSEOF"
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
# Launch UE editor in game mode
cd "$WORKSPACE/UnrealEngine"
timeout 600 ./Engine/Binaries/Linux/UnrealEditor \
    "$WORKSPACE/Farmland/Farmland.uproject" -game -windowed -ResX=1280 -ResY=720 \
    -log 2>&1 | tee "$WORKSPACE/b1_launch.log" &
UE_PID=$!
sleep 120  # let it boot
# record demo
log "Recording 30 s demo with ffmpeg"
ffmpeg -y -f x11grab -s 1280x720 -i :99 -t 30 -c:v libx264 -preset veryfast \
    "$WORKSPACE/farmland_demo.mp4" 2>&1 | tail -5 | tee -a "$LOG"
kill $UE_PID 2>/dev/null
touch "$WORKSPACE/stage5_done.flag"
log "STAGE 5 done (demo → farmland_demo.mp4)"
deadline_check

# ===== STAGE 6: upload demo =====
log "STAGE 6: upload demo to gdrive"
rclone copy "$WORKSPACE/farmland_demo.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/b1_launch.log" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
touch "$WORKSPACE/stage6_done.flag"
log "STAGE 6 done"

# ===== STAGE 7: build docker image =====
log "STAGE 7: Docker image with prebuilt UE5 + Farmland + AirSim"
cat > "$WORKSPACE/Dockerfile.farmland" << "DOCKEREOF"
FROM nvidia/cuda:12.2.0-devel-ubuntu22.04
RUN apt-get update && apt-get install -y xvfb libvulkan1 libxcb-xinerama0 libxcb-cursor0 libgl1 libsndio7.0 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY UnrealEngine /app/UnrealEngine
COPY Farmland /app/Farmland
COPY Cosys-AirSim/Unreal/Plugins /app/Farmland/Plugins
COPY run.sh /app/run.sh
CMD ["/app/run.sh"]
DOCKEREOF
cat > "$WORKSPACE/run.sh" << "RUNEOF"
#!/bin/bash
Xvfb :99 -screen 0 1920x1080x24 &
export DISPLAY=:99
exec /app/UnrealEngine/Engine/Binaries/Linux/UnrealEditor \
    /app/Farmland/Farmland.uproject -game -windowed -ResX=1280 -ResY=720
RUNEOF
chmod +x "$WORKSPACE/run.sh"
# build image (huge — 50+ GB). Use docker save → zstd → gdrive (docker push to registry impractical)
apt-get install -y docker.io >/dev/null 2>&1
systemctl start docker 2>/dev/null || service docker start 2>/dev/null
cd "$WORKSPACE"
docker build -t airsim-farmland:1.0 -f Dockerfile.farmland . 2>&1 | tail -20 | tee -a "$LOG"
log "saving docker image → gdrive"
docker save airsim-farmland:1.0 | zstd -6 -T0 > "$WORKSPACE/airsim-farmland-1.0.docker.tar.zst"
DSZ=$(du -h "$WORKSPACE/airsim-farmland-1.0.docker.tar.zst" | cut -f1)
log "docker image: $DSZ"
rclone copy --progress "$WORKSPACE/airsim-farmland-1.0.docker.tar.zst" \
    gdrive:airsim_farmland_docker/ 2>&1 | tail -5 | tee -a "$LOG"
touch "$WORKSPACE/stage7_done.flag"
log "STAGE 7 done"

# ===== all done =====
log "=== ALL STAGES COMPLETE ==="
self_destroy "all_done"
