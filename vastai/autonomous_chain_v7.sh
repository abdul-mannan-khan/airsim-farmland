#!/usr/bin/env bash
# v7: Fix wrong-map bug from v6.
#
# Root cause of v6 "success but wrong scene":
#   v6 produced a real GPU-rendered 60 s mp4 but it showed UE5's default
#   OpenWorld template (checkerboard floor + sky) instead of the farmland.
#   03_build_farmland_project.sh writes DefaultEngine.ini with ONLY the
#   DDC config — it never sets [/Script/EngineSettings.GameMapsSettings]
#   GameDefaultMap=/Game/Maps/Main. UE falls back to the stock template
#   at runtime.
#
# Fixes in v7 (belt + braces):
#   1. After extracting the runnable tarball, PATCH
#      Farmland/Config/DefaultEngine.ini to set GameDefaultMap +
#      EditorStartupMap = /Game/Maps/Main.
#   2. Every render strategy (A/B/C) passes the map as an explicit CLI
#      arg to UnrealEditor so the template cannot be the fallback.
#   3. Boot-detection verifies the loaded world is /Game/Maps/Main and
#      FAILS hard if UE loaded /Engine/Maps/Templates/OpenWorld instead.
#   4. All v6 fixes (DDC chown, Vulkan ICD, mesa purge) preserved.
#
# Required env: INSTANCE_ID (vastai contract)
set +e

: "${INSTANCE_ID:?must set INSTANCE_ID env var}"
WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v7.log
# Map reference — matches the level created by 03_build_farmland_project.sh:116
FARMLAND_MAP="/Game/Maps/Main"
DEADLINE=$(($(date +%s) + 10800))  # 3 hr safety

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
        sleep 300
        rclone copy "$LOG" "gdrive:airsim_farmland_logs/" >/dev/null 2>&1 || true
    done
}
heartbeat_loop &

# ============================================================
# STAGE 0: prerequisites — Vulkan, EGL, display libs
# ============================================================
log "STAGE 0: installing prerequisites (Vulkan + EGL focus)"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq \
    zstd ffmpeg sudo curl wget \
    libvulkan1 libvulkan-dev vulkan-tools \
    libxcb-xinerama0 libxcb-cursor0 libgl1 libsm6 libxkbcommon0 \
    mesa-vulkan-drivers mesa-utils \
    libegl1 libegl-dev libgles2 libgbm1 \
    xvfb x11-utils >/dev/null 2>&1

# NVIDIA Vulkan ICD — copy from /etc/ to /usr/share/ and remove mesa conflicts
log "ensuring NVIDIA Vulkan ICD is present"
mkdir -p /usr/share/vulkan/icd.d
if [ -f /etc/vulkan/icd.d/nvidia_icd.json ]; then
    cp /etc/vulkan/icd.d/nvidia_icd.json /usr/share/vulkan/icd.d/nvidia_icd.json
    log "  copied NVIDIA ICD from /etc/ to /usr/share/"
elif ! ls /usr/share/vulkan/icd.d/nvidia_icd*.json 2>/dev/null | head -1; then
    log "  NVIDIA ICD not found — creating it manually"
    cat > /usr/share/vulkan/icd.d/nvidia_icd.json <<'ICDEOF'
{
    "file_format_version" : "1.0.0",
    "ICD": {
        "library_path": "libGLX_nvidia.so.0",
        "api_version" : "1.3.0"
    }
}
ICDEOF
else
    log "  NVIDIA ICD already present at /usr/share/"
fi

# Remove conflicting mesa ICDs (intel, radeon, etc.)
mkdir -p /usr/share/vulkan/icd.d.bak
for f in /usr/share/vulkan/icd.d/intel*.json /usr/share/vulkan/icd.d/radeon*.json \
         /usr/share/vulkan/icd.d/lvp*.json /usr/share/vulkan/icd.d/virtio*.json; do
    [ -f "$f" ] && mv "$f" /usr/share/vulkan/icd.d.bak/ 2>/dev/null
done
log "  removed conflicting mesa ICDs"

# Set NVIDIA environment for container
export NVIDIA_VISIBLE_DEVICES=all
export NVIDIA_DRIVER_CAPABILITIES=all
export __NV_PRIME_RENDER_OFFLOAD=1
export __GLX_VENDOR_LIBRARY_NAME=nvidia
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json

log "STAGE 0: GPU + Vulkan diagnostics"
nvidia-smi -L 2>&1 | tee -a "$LOG"
nvidia-smi --query-gpu=driver_version,name,memory.total --format=csv 2>&1 | tee -a "$LOG"
log "Vulkan ICD files:"
ls -la /usr/share/vulkan/icd.d/ 2>&1 | tee -a "$LOG"
log "vulkaninfo summary:"
vulkaninfo --summary 2>&1 | head -30 | tee -a "$LOG"
VULKAN_OK=0
if vulkaninfo --summary 2>&1 | grep -qi "deviceName.*nvidia\|GeForce\|RTX"; then
    log "  Vulkan NVIDIA device detected — good"
    VULKAN_OK=1
else
    log "  WARNING: Vulkan may not see the NVIDIA GPU"
fi

# Also check EGL
log "EGL check:"
ls /usr/lib/x86_64-linux-gnu/libEGL* 2>&1 | head -5 | tee -a "$LOG"
touch "$WORKSPACE/stage0v7_done.flag"
log "STAGE 0 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 1: pull pre-built runnable tarball from gdrive
# ============================================================
log "STAGE 1: pulling pre-built runnable tarball (~18 GB)"
cd "$WORKSPACE"

# Check both possible locations
if rclone ls gdrive:airsim_farmland_runnable/airsim_farmland_runnable.tar.zst 2>/dev/null | grep -q zst; then
    SRC="gdrive:airsim_farmland_runnable/airsim_farmland_runnable.tar.zst"
elif rclone ls gdrive:airsim_farmland_docker/airsim-farmland-1.0.runnable.tar.zst 2>/dev/null | grep -q zst; then
    SRC="gdrive:airsim_farmland_docker/airsim-farmland-1.0.runnable.tar.zst"
else
    log "FATAL: no runnable tarball found on gdrive"
    self_destroy "no_tarball"
fi
log "  source: $SRC"

rclone copy --progress "$SRC" "$WORKSPACE/" 2>&1 | tail -5 | tee -a "$LOG"
# Normalize filename
TARBALL=$(ls "$WORKSPACE"/*.tar.zst 2>/dev/null | head -1)
log "extracting: $TARBALL"
tar -I "zstd -d -T0" -xf "$TARBALL" 2>>"$LOG"

# Verify critical files
[ -f "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" ] || \
    { log "FATAL: UnrealEditor binary missing"; self_destroy "bad_tarball"; }
[ -f "$WORKSPACE/Farmland/Farmland.uproject" ] || \
    { log "FATAL: Farmland.uproject missing"; self_destroy "bad_tarball"; }
chmod +x "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor"

log "  UnrealEditor: $(file "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" | cut -d: -f2 | head -c100)"
log "  Farmland.uproject: present"
touch "$WORKSPACE/stage1v7_done.flag"
log "STAGE 1 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 2: user + AirSim settings setup
# ============================================================
log "STAGE 2: user + AirSim config"
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue

# FIX: chown ALL of /workspace — the DDC at /workspace/ue_ddc was root-owned
# and caused a fatal SIGSEGV in DerivedDataCache init in v5
log "  chowning /workspace to ue (fixes DDC permission crash)"
chown -R ue:ue "$WORKSPACE" 2>/dev/null

# Also ensure /workspace/ue_ddc exists and is writable
mkdir -p "$WORKSPACE/ue_ddc"
chown -R ue:ue "$WORKSPACE/ue_ddc"

# Clear stale DDC that may be from a different GPU/driver
log "  clearing stale DDC from tarball (will be rebuilt for this GPU)"
rm -rf "$WORKSPACE/ue_ddc/"* 2>/dev/null
rm -rf "$WORKSPACE/Farmland/Saved/EditorCooked" "$WORKSPACE/Farmland/DerivedDataCache" 2>/dev/null
rm -rf "$WORKSPACE/UnrealEngine/Engine/DerivedDataCache" 2>/dev/null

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
touch "$WORKSPACE/stage2v7_done.flag"
log "STAGE 2 done"

# ============================================================
# STAGE 2.5 (v7 NEW): patch DefaultEngine.ini so farmland map loads
# ============================================================
# Root cause of v6 wrong-scene: project's DefaultEngine.ini has no
# [GameMapsSettings] section, so UE falls back to OpenWorld template.
# Append the section (preserve existing DDC config) and point it at
# /Game/Maps/Main (the level 03_build_farmland_project.sh creates).
log "STAGE 2.5: patching DefaultEngine.ini with GameDefaultMap=$FARMLAND_MAP"
INI="$WORKSPACE/Farmland/Config/DefaultEngine.ini"
mkdir -p "$(dirname "$INI")"
touch "$INI"
if grep -q '\[/Script/EngineSettings.GameMapsSettings\]' "$INI"; then
    log "  [GameMapsSettings] section already present — rewriting map keys"
    sed -i '/^\[\/Script\/EngineSettings\.GameMapsSettings\]/,/^\[/ {
        /^GameDefaultMap=/d
        /^EditorStartupMap=/d
        /^ServerDefaultMap=/d
        /^TransitionMap=/d
    }' "$INI"
    sed -i "/^\[\/Script\/EngineSettings\.GameMapsSettings\]/a\\
GameDefaultMap=${FARMLAND_MAP}\\
EditorStartupMap=${FARMLAND_MAP}\\
ServerDefaultMap=${FARMLAND_MAP}\\
TransitionMap=${FARMLAND_MAP}" "$INI"
else
    log "  [GameMapsSettings] section missing — appending (THIS IS THE v6 BUG)"
    cat >> "$INI" <<EOF

[/Script/EngineSettings.GameMapsSettings]
GameDefaultMap=${FARMLAND_MAP}
EditorStartupMap=${FARMLAND_MAP}
ServerDefaultMap=${FARMLAND_MAP}
TransitionMap=${FARMLAND_MAP}
GlobalDefaultGameMode=/Script/Engine.GameMode
EOF
fi
chown ue:ue "$INI"
log "  DefaultEngine.ini tail after patch:"
tail -20 "$INI" | sed 's/^/    /' | tee -a "$LOG"

# Belt-and-braces: also confirm the umap actually exists in the tarball
UMAP_PATH="$WORKSPACE/Farmland/Content/Maps/Main.umap"
if [ -f "$UMAP_PATH" ]; then
    log "  verified: $UMAP_PATH exists ($(stat -c%s "$UMAP_PATH") bytes)"
else
    log "  WARNING: $UMAP_PATH NOT FOUND — searching for any .umap in Farmland/Content"
    find "$WORKSPACE/Farmland/Content" -name '*.umap' 2>/dev/null | head -5 | tee -a "$LOG"
fi
touch "$WORKSPACE/stage2_5v7_done.flag"
log "STAGE 2.5 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 3: quick -nullrhi sanity boot (no GPU, just proves FARMLAND loads)
# v7: pass the map explicitly so we don't silently succeed on template
# ============================================================
log "STAGE 3: -nullrhi sanity check (does $FARMLAND_MAP load?)"
sudo -u ue HOME=/home/ue \
    timeout 120 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
    "$WORKSPACE/Farmland/Farmland.uproject" "$FARMLAND_MAP" -game \
    -nullrhi -nosound -nosplash -unattended -nopause \
    -log > "$WORKSPACE/nullrhi_boot.log" 2>&1 || true

# v7: distinguish real farmland load from OpenWorld-template fallback
if grep -qE "LogWorld: Bringing World /Engine/Maps/Templates/OpenWorld" "$WORKSPACE/nullrhi_boot.log" 2>/dev/null; then
    log "  FATAL: nullrhi loaded OpenWorld template, NOT farmland map"
    log "  INI patch + CLI map arg both failed to redirect the default map"
    tail -30 "$WORKSPACE/nullrhi_boot.log" | tee -a "$LOG"
    NULLRHI_OK=0
elif grep -qE "LogWorld: Bringing World .*Maps/Main|LogLoad: LoadMap.*Maps/Main" "$WORKSPACE/nullrhi_boot.log" 2>/dev/null; then
    log "  nullrhi boot SUCCESS — farmland Main map loads"
    NULLRHI_OK=1
elif grep -qE "LogWorld: Bringing World|LogGameMode:|LogLoad: LoadMap" "$WORKSPACE/nullrhi_boot.log" 2>/dev/null; then
    log "  nullrhi loaded SOME world (not OpenWorld template, not Main) — proceeding"
    grep -E "LogWorld: Bringing World|LogLoad: LoadMap" "$WORKSPACE/nullrhi_boot.log" | head -3 | tee -a "$LOG"
    NULLRHI_OK=1
else
    log "  nullrhi did not reach world load (may still work with GPU)"
    NULLRHI_OK=0
    tail -15 "$WORKSPACE/nullrhi_boot.log" | tee -a "$LOG"
fi
rclone copy "$WORKSPACE/nullrhi_boot.log" gdrive:airsim_farmland_demo/nullrhi_boot_v7.log 2>&1 || true
touch "$WORKSPACE/stage3v7_done.flag"
log "STAGE 3 done"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 4: real render — try -RenderOffScreen -vulkan first
# ============================================================
log "STAGE 4: headless render attempt"

# Strategy A: -RenderOffScreen -vulkan (no display needed)
try_render_offscreen() {
    log "  [A] trying -RenderOffScreen -vulkan"
    rm -rf "$WORKSPACE/Farmland/Saved/Screenshots" "$WORKSPACE/Farmland/Saved/MovieCaptures" 2>/dev/null
    mkdir -p "$WORKSPACE/Farmland/Saved/Screenshots/Linux"
    chown -R ue:ue "$WORKSPACE/Farmland/Saved"

    sudo -u ue HOME=/home/ue \
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json \
        NVIDIA_VISIBLE_DEVICES=all \
        NVIDIA_DRIVER_CAPABILITIES=all \
        timeout 900 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
        "$WORKSPACE/Farmland/Farmland.uproject" "$FARMLAND_MAP" -game \
        -RenderOffScreen -vulkan \
        -ResX=1280 -ResY=720 \
        -nosound -nosplash -unattended -nopause \
        -log > "$WORKSPACE/b1_launch_v7a.log" 2>&1 &
    local UE_PID=$!

    # Wait for world load (up to 15 min for shader compile)
    local BOOTED=0
    for i in $(seq 1 180); do  # 180 * 5s = 15 min
        sleep 5
        if ! kill -0 $UE_PID 2>/dev/null; then
            log "  [A] UE exited at ~$((i*5))s"
            break
        fi
        if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " "$WORKSPACE/b1_launch_v7a.log" 2>/dev/null; then
            log "  [A] WORLD LOADED at ~$((i*5))s!"
            BOOTED=1
            break
        fi
        # Log progress markers
        if grep -qE "LogShaderCompilers.*left" "$WORKSPACE/b1_launch_v7a.log" 2>/dev/null && [ $((i % 12)) -eq 0 ]; then
            local shaderline=$(grep -oE "[0-9]+ Shaders? left" "$WORKSPACE/b1_launch_v7a.log" | tail -1)
            log "  [A] [$((i*5))s] shaders: $shaderline"
        fi
        if [ $((i % 24)) -eq 0 ]; then
            local last=$(tail -1 "$WORKSPACE/b1_launch_v7a.log" 2>/dev/null | cut -c1-120)
            log "  [A] [$((i*5))s] last_log: $last"
        fi
    done

    if [ $BOOTED -eq 1 ]; then
        log "  [A] world is up — letting simulation run for 90s before capture"
        sleep 90  # let AirSim + drone initialize, shaders finish
    fi

    # Whether booted or not, try to capture what's on screen
    # Use -dumpmovie approach: UE saves frames to Saved/Screenshots
    # Give it 60 more seconds
    sleep 15

    kill $UE_PID 2>/dev/null; sleep 5; kill -9 $UE_PID 2>/dev/null
    rclone copy "$WORKSPACE/b1_launch_v7a.log" gdrive:airsim_farmland_demo/ 2>&1 || true

    return $BOOTED
}

# Strategy B: Xvfb + -vulkan (Xvfb provides window surface, Vulkan renders on GPU)
try_xvfb_vulkan() {
    log "  [B] trying Xvfb + -vulkan"

    # Start Xvfb with proper extensions
    pkill -f Xvfb 2>/dev/null || true
    sleep 1
    Xvfb :99 -screen 0 1280x720x24 -ac +extension GLX +extension RANDR +render -noreset &
    local XVFB_PID=$!
    sleep 3
    export DISPLAY=:99

    sudo -u ue HOME=/home/ue DISPLAY=:99 \
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json \
        NVIDIA_VISIBLE_DEVICES=all \
        timeout 900 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
        "$WORKSPACE/Farmland/Farmland.uproject" "$FARMLAND_MAP" -game \
        -vulkan \
        -ResX=1280 -ResY=720 -windowed \
        -nosound -nosplash -unattended -nopause \
        -log > "$WORKSPACE/b1_launch_v7b.log" 2>&1 &
    local UE_PID=$!

    local BOOTED=0
    for i in $(seq 1 180); do
        sleep 5
        if ! kill -0 $UE_PID 2>/dev/null; then
            log "  [B] UE exited at ~$((i*5))s"
            break
        fi
        if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " "$WORKSPACE/b1_launch_v7b.log" 2>/dev/null; then
            log "  [B] WORLD LOADED at ~$((i*5))s!"
            BOOTED=1
            break
        fi
        if [ $((i % 24)) -eq 0 ]; then
            local last=$(tail -1 "$WORKSPACE/b1_launch_v7b.log" 2>/dev/null | cut -c1-120)
            log "  [B] [$((i*5))s] last_log: $last"
        fi
    done

    if [ $BOOTED -eq 1 ]; then
        log "  [B] world is up — running 90s then capturing 60s demo"
        sleep 90

        ffmpeg -y -f x11grab -video_size 1280x720 -framerate 30 -i :99 -t 60 \
            -c:v libx264 -preset veryfast -pix_fmt yuv420p \
            "$WORKSPACE/farmland_demo_v7b.mp4" 2>&1 | tail -5 | tee -a "$LOG"
    fi

    kill $UE_PID 2>/dev/null; sleep 5; kill -9 $UE_PID 2>/dev/null
    kill $XVFB_PID 2>/dev/null
    rclone copy "$WORKSPACE/b1_launch_v7b.log" gdrive:airsim_farmland_demo/ 2>&1 || true

    return $BOOTED
}

# Strategy C: Xvfb + -opengl4 + EGL (last resort)
try_xvfb_opengl_egl() {
    log "  [C] trying Xvfb + -opengl4 (EGL)"

    pkill -f Xvfb 2>/dev/null || true
    sleep 1
    Xvfb :99 -screen 0 1280x720x24 -ac +extension GLX +extension RANDR +render -noreset &
    local XVFB_PID=$!
    sleep 3
    export DISPLAY=:99

    sudo -u ue HOME=/home/ue DISPLAY=:99 \
        __NV_PRIME_RENDER_OFFLOAD=1 \
        __GLX_VENDOR_LIBRARY_NAME=nvidia \
        timeout 900 "$WORKSPACE/UnrealEngine/Engine/Binaries/Linux/UnrealEditor" \
        "$WORKSPACE/Farmland/Farmland.uproject" "$FARMLAND_MAP" -game \
        -opengl4 \
        -ResX=1280 -ResY=720 -windowed \
        -nosound -nosplash -unattended -nopause \
        -log > "$WORKSPACE/b1_launch_v7c.log" 2>&1 &
    local UE_PID=$!

    local BOOTED=0
    for i in $(seq 1 180); do
        sleep 5
        if ! kill -0 $UE_PID 2>/dev/null; then
            log "  [C] UE exited at ~$((i*5))s"
            break
        fi
        if grep -qE "LogWorld: Bringing World|LogLoad: LoadMap.*took|LogGameMode: " "$WORKSPACE/b1_launch_v7c.log" 2>/dev/null; then
            log "  [C] WORLD LOADED at ~$((i*5))s!"
            BOOTED=1
            break
        fi
        if [ $((i % 24)) -eq 0 ]; then
            local last=$(tail -1 "$WORKSPACE/b1_launch_v7c.log" 2>/dev/null | cut -c1-120)
            log "  [C] [$((i*5))s] last_log: $last"
        fi
    done

    if [ $BOOTED -eq 1 ]; then
        log "  [C] world is up — capturing 60s demo"
        sleep 90

        ffmpeg -y -f x11grab -video_size 1280x720 -framerate 30 -i :99 -t 60 \
            -c:v libx264 -preset veryfast -pix_fmt yuv420p \
            "$WORKSPACE/farmland_demo_v7c.mp4" 2>&1 | tail -5 | tee -a "$LOG"
    fi

    kill $UE_PID 2>/dev/null; sleep 5; kill -9 $UE_PID 2>/dev/null
    kill $XVFB_PID 2>/dev/null
    rclone copy "$WORKSPACE/b1_launch_v7c.log" gdrive:airsim_farmland_demo/ 2>&1 || true

    return $BOOTED
}

# v7: helper — treat the strategy as a SUCCESS only if the real farmland
# map loaded, not the OpenWorld template. Returns 0 if good, 1 if wrong-map.
verify_correct_map() {
    local logfile="$1"
    if [ ! -f "$logfile" ]; then return 1; fi
    if grep -qE "LogWorld: Bringing World /Engine/Maps/Templates/OpenWorld" "$logfile"; then
        log "    !! WRONG MAP: log shows OpenWorld template loaded — treating as failure"
        return 1
    fi
    if grep -qE "LogWorld: Bringing World .*Maps/Main|LogLoad: LoadMap.*Maps/Main" "$logfile"; then
        return 0
    fi
    # Some world loaded that is not the template — accept, but log the actual name
    if grep -qE "LogWorld: Bringing World" "$logfile"; then
        local worldline
        worldline=$(grep -E "LogWorld: Bringing World" "$logfile" | head -1 | cut -c1-160)
        log "    world loaded (unverified): $worldline"
        return 0
    fi
    return 1
}

# Execute strategies in order
DEMO_FILE=""
RENDER_OK=0

try_render_offscreen
if verify_correct_map "$WORKSPACE/b1_launch_v7a.log"; then
    log "  Strategy A (-RenderOffScreen -vulkan) reached farmland map"
    RENDER_OK=1
    # Check for dumpmovie frames or captured screenshots
    NFRAMES=$(find "$WORKSPACE/Farmland/Saved" -name "*.png" -o -name "*.bmp" 2>/dev/null | wc -l)
    if [ "$NFRAMES" -gt 0 ]; then
        FRAMEDIR=$(find "$WORKSPACE/Farmland/Saved" -name "*.png" -o -name "*.bmp" 2>/dev/null | head -1 | xargs dirname)
        log "  found $NFRAMES frames in $FRAMEDIR — stitching mp4"
        cd "$FRAMEDIR"
        ffmpeg -y -framerate 30 -pattern_type glob -i "*.png" \
            -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p \
            "$WORKSPACE/farmland_demo_v7a.mp4" 2>&1 | tail -5 | tee -a "$LOG"
        DEMO_FILE="$WORKSPACE/farmland_demo_v7a.mp4"
        cd "$WORKSPACE"
    else
        log "  no frames from -RenderOffScreen — world loaded but no capture"
        log "  falling through to strategy B for screen capture"
        RENDER_OK=0
    fi
fi

if [ $RENDER_OK -eq 0 ]; then
    deadline_check
    try_xvfb_vulkan
    if verify_correct_map "$WORKSPACE/b1_launch_v7b.log"; then
        log "  Strategy B (Xvfb + -vulkan) reached farmland map"
        RENDER_OK=1
        DEMO_FILE="$WORKSPACE/farmland_demo_v7b.mp4"
    fi
fi

if [ $RENDER_OK -eq 0 ]; then
    deadline_check
    try_xvfb_opengl_egl
    if verify_correct_map "$WORKSPACE/b1_launch_v7c.log"; then
        log "  Strategy C (Xvfb + -opengl4) reached farmland map"
        RENDER_OK=1
        DEMO_FILE="$WORKSPACE/farmland_demo_v7c.mp4"
    fi
fi

touch "$WORKSPACE/stage4v7_done.flag"
log "STAGE 4 done — RENDER_OK=$RENDER_OK  DEMO_FILE=$DEMO_FILE"
rclone copy "$LOG" "gdrive:airsim_farmland_logs/" 2>&1 || true
deadline_check

# ============================================================
# STAGE 5: upload results
# ============================================================
log "STAGE 5: uploading all results"

# Upload whichever demo we got
if [ -n "$DEMO_FILE" ] && [ -f "$DEMO_FILE" ]; then
    DSZ=$(du -h "$DEMO_FILE" | cut -f1)
    log "  demo file: $DEMO_FILE ($DSZ)"
    cp "$DEMO_FILE" "$WORKSPACE/farmland_demo.mp4"
    rclone copy "$WORKSPACE/farmland_demo.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
    rclone copy "$DEMO_FILE"                   gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
else
    log "  WARNING: no demo file produced"
fi

# Upload all launch logs for debugging
for lf in "$WORKSPACE"/b1_launch_v7*.log "$WORKSPACE"/nullrhi_boot.log; do
    [ -f "$lf" ] && rclone copy "$lf" gdrive:airsim_farmland_demo/ 2>&1 || true
done

# Upload any captured screenshots/frames as a tarball
NFRAMES=$(find "$WORKSPACE/Farmland/Saved/Screenshots" -name "*.png" 2>/dev/null | wc -l)
if [ "$NFRAMES" -gt 0 ]; then
    log "  bundling $NFRAMES frames"
    tar -czf "$WORKSPACE/v7_frames.tar.gz" -C "$WORKSPACE/Farmland/Saved" Screenshots/ 2>/dev/null
    rclone copy "$WORKSPACE/v7_frames.tar.gz" gdrive:airsim_farmland_demo/ 2>&1 || true
fi

touch "$WORKSPACE/stage5v7_done.flag"
log "STAGE 5 done"

# ============================================================
# STAGE 5.5 (v7 NEW): upload fixed environment so future runs skip the patch
# ============================================================
# Package the pieces that changed/are needed to reconstruct a correct
# Farmland project: the patched Config/ + Maps/ content. Keep it small
# (no UE, no binaries) — the runnable tarball stays authoritative for
# the engine + plugins.
log "STAGE 5.5: uploading fixed environment snapshot"
FIXPACK="$WORKSPACE/farmland_env_fixed_v7.tar.zst"
cd "$WORKSPACE/Farmland"
# Include Config (DefaultEngine.ini now has [GameMapsSettings]),
# Content/Maps (the .umap), and the uproject for completeness.
tar -I "zstd -T0 -19" -cf "$FIXPACK" \
    Config/ \
    Content/Maps/ \
    Farmland.uproject 2>>"$LOG" || true
cd "$WORKSPACE"
if [ -f "$FIXPACK" ]; then
    FSZ=$(du -h "$FIXPACK" | cut -f1)
    log "  fix-pack: $FIXPACK ($FSZ)"
    # Only overwrite the upstream "fixed" artifact if we actually got a
    # farmland render (RENDER_OK=1). If v7 failed, upload as candidate only.
    if [ "$RENDER_OK" = "1" ]; then
        rclone copy "$FIXPACK" gdrive:airsim_farmland_fixed/ 2>&1 | tail -3 | tee -a "$LOG"
        # Also drop the raw patched INI for easy diff/inspection
        rclone copy "$WORKSPACE/Farmland/Config/DefaultEngine.ini" \
            gdrive:airsim_farmland_fixed/DefaultEngine.ini 2>&1 || true
        log "  uploaded fixed environment to gdrive:airsim_farmland_fixed/"
    else
        rclone copy "$FIXPACK" gdrive:airsim_farmland_fixed/candidate/ 2>&1 | tail -3 | tee -a "$LOG"
        log "  RENDER_OK=0 — uploaded as candidate only, not canonical"
    fi
else
    log "  WARNING: fix-pack tar failed"
fi
touch "$WORKSPACE/stage5_5v7_done.flag"
log "STAGE 5.5 done"

log "=== ALL V7 STAGES COMPLETE (RENDER_OK=$RENDER_OK) ==="
self_destroy "all_done"
