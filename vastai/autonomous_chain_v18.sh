#!/usr/bin/env bash
# v18 — FIRST real wheat-field render. Forks v17b (working NVIDIA ICD
# install) and replaces the AirSim path with:
#   1) UE5 5.4 prebuilt pull from gdrive cache
#   2) Minimal Farmland.uproject (Python + EditorScripting plugins)
#   3) FarmlandEditor target build (no AirSim plugin — keeps it lean)
#   4) build_wheat_scene_v18.py  — creates /Game/Farmland/Maps/Wheat
#      with 62.5k wheat-stalk HISM instances + golden material + sun
#      + LevelSequence FlyOver camera orbit.
#   5) render_wheat_mrq_v18.py  — Movie Render Queue renders the sequence
#      to PNGs at 1280x720.
#   6) ffmpeg stitches to mp4, uploads.
#
# This addresses the v16/v17 core complaint: "graphics look like bushes,
# not wheat/rice" — v18 renders an ACTUAL field of golden cylinders.
#
# ~45-60 min on an RTX 4090 (most of that is UE5 tarball extract + editor
# build + MRQ render). Chain has a 2.5 hr deadline safety net.
set +e

WORKSPACE=/workspace
LOG=$WORKSPACE/autonomous_v18.log
DEADLINE=$(($(date +%s) + 9000))  # 2.5 hr safety

log() { echo "[$(date -u +%FT%TZ)] $*" | tee -a "$LOG"; }

# Smart INSTANCE_ID resolution (inherited from v16/v17)
resolve_instance_id() {
    local raw="${INSTANCE_ID:-}"
    if [[ "$raw" =~ ^[0-9]+$ ]] && [ "$raw" -gt 0 ]; then
        log "INSTANCE_ID=$raw is numeric — using as-is"
        return 0
    fi
    log "INSTANCE_ID='$raw' not numeric — looking up via vastai API"
    local key
    key=$(cat /root/.config/vastai/vast_api_key 2>/dev/null)
    [ -z "$key" ] && { log "  no api key; deadline-only safety"; return 1; }
    local found
    found=$(curl -sS "https://console.vast.ai/api/v0/instances/?api_key=$key" 2>/dev/null \
        | python3 -c "
import json, sys
data = json.load(sys.stdin)
running = [i for i in data.get('instances', []) if i.get('actual_status') == 'running']
if running:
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
        local key
        key=$(cat /root/.config/vastai/vast_api_key 2>/dev/null)
        curl -sS -X DELETE "https://console.vast.ai/api/v0/instances/$INSTANCE_ID/?api_key=$key" 2>&1 | tee -a "$LOG" | tail -2 || true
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

mkdir -p "$WORKSPACE"
cd "$WORKSPACE"

# ============================================================
# STAGE 0: apt + NVIDIA Vulkan ICD (v17b logic, proven)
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
    iproute2 netcat-openbsd \
    clang-15 lld-15 libicu-dev mono-complete \
    dotnet-sdk-8.0 \
    libnss3 libatk1.0-0 libatk-bridge2.0-0 libcups2 \
    libgtk-3-0 libxcomposite1 libxrandr2 libasound2 \
    libpangocairo-1.0-0 libxdamage1 \
    >/dev/null 2>&1

# v17b ICD install — see memory vastai_vulkan_icd_fix.md
log "v18 GPU + ICD install (v17b logic)"
mkdir -p /usr/share/vulkan/icd.d
DRV_VER=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1 | tr -d ' ')
DRV_MAJOR=$(echo "$DRV_VER" | cut -d. -f1)
log "  driver: ${DRV_VER:-UNKNOWN} (major=${DRV_MAJOR:-?})"

if [ -n "$DRV_MAJOR" ] && [ "$DRV_MAJOR" -ge 400 ]; then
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

LIB_GLX=$(ldconfig -p 2>/dev/null | grep -E 'libGLX_nvidia\.so\.0' | awk '{print $NF}' | head -1)
[ -z "$LIB_GLX" ] && LIB_GLX=$(find /usr/lib -name 'libGLX_nvidia.so.*' 2>/dev/null | head -1)
log "  libGLX_nvidia.so.0 path: ${LIB_GLX:-NOT FOUND}"

for src in /etc/vulkan/icd.d/nvidia_icd.json \
           /usr/share/vulkan/icd.d/nvidia_icd.json \
           $(find /usr -name 'nvidia_icd*.json' 2>/dev/null); do
    if [ -f "$src" ]; then
        cp "$src" /usr/share/vulkan/icd.d/nvidia_icd.json 2>/dev/null && log "  ICD JSON from $src"
        break
    fi
done

if [ ! -f /usr/share/vulkan/icd.d/nvidia_icd.json ] && [ -n "$LIB_GLX" ]; then
    cat > /usr/share/vulkan/icd.d/nvidia_icd.json <<ICDEOF
{"file_format_version":"1.0.0","ICD":{"library_path":"$LIB_GLX","api_version":"1.3.0"}}
ICDEOF
    log "  wrote stub ICD -> $LIB_GLX"
fi

mkdir -p /usr/share/vulkan/icd.d.bak
for f in /usr/share/vulkan/icd.d/intel*.json /usr/share/vulkan/icd.d/radeon*.json \
         /usr/share/vulkan/icd.d/lvp*.json /usr/share/vulkan/icd.d/virtio*.json; do
    [ -f "$f" ] && mv "$f" /usr/share/vulkan/icd.d.bak/ 2>/dev/null
done

export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json
export NVIDIA_DRIVER_CAPABILITIES=all
export NVIDIA_VISIBLE_DEVICES=all

if vulkaninfo --summary 2>&1 | grep -qiE 'deviceName.*(nvidia|geforce|rtx|tesla|quadro|a100|h100)'; then
    log "  GPU OK — vulkaninfo sees NVIDIA device"
else
    log "  WARNING: vulkaninfo can't see NVIDIA — will try UE anyway"
    vulkaninfo --summary 2>&1 | head -15 | tee -a "$LOG"
fi

nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv | tee -a "$LOG"
touch "$WORKSPACE/stage0v18_done.flag"
log "STAGE 0 done"
deadline_check

# ============================================================
# STAGE 1: pull UE5 5.4 prebuilt from gdrive cache (~25 GB compressed)
# ============================================================
log "STAGE 1: pulling UE5 5.4 prebuilt from gdrive"
UE_REMOTE="gdrive:airsim_farmland_ue5_cache/ue5_5.4_prebuilt_linux.tar.zst"
UE_TARBALL="$WORKSPACE/ue5_5.4_prebuilt_linux.tar.zst"
UE_DIR="$WORKSPACE/UnrealEngine"

if [ -x "$UE_DIR/Engine/Binaries/Linux/UnrealEditor" ]; then
    log "  UE5 already present, skipping pull"
else
    log "  rclone copying UE5 prebuilt (≈25 GB, may take 4–10 min)"
    rclone copy --progress "$UE_REMOTE" "$WORKSPACE/" 2>&1 | tail -3 | tee -a "$LOG"
    deadline_check
    if [ ! -f "$UE_TARBALL" ]; then
        log "FATAL: UE5 tarball not present at $UE_TARBALL (ls:)"
        ls -la "$WORKSPACE/" | tee -a "$LOG"
        self_destroy "ue5_pull_fail"
    fi
    log "  extracting UE5 (≈40 GB uncompressed, ~5 min)"
    mkdir -p "$UE_DIR"
    tar -I "zstd -d -T0" -xf "$UE_TARBALL" -C "$UE_DIR" 2>&1 | tail -3 | tee -a "$LOG"
    rm -f "$UE_TARBALL"
    if [ ! -x "$UE_DIR/Engine/Binaries/Linux/UnrealEditor" ]; then
        log "FATAL: UnrealEditor binary missing after extract"
        ls -la "$UE_DIR/Engine/Binaries/Linux/" 2>&1 | tee -a "$LOG"
        self_destroy "ue5_extract_fail"
    fi
fi
log "  UE5 ready at $UE_DIR"
touch "$WORKSPACE/stage1v18_done.flag"
log "STAGE 1 done"
deadline_check

# ============================================================
# STAGE 2: pull scene-builder + render scripts from gdrive
# ============================================================
log "STAGE 2: pulling v18 scene-builder + MRQ render scripts"
rclone copy gdrive:airsim_farmland_scripts/build_wheat_scene_v18.py  "$WORKSPACE/" 2>&1 | tail -3 | tee -a "$LOG"
rclone copy gdrive:airsim_farmland_scripts/render_wheat_mrq_v18.py   "$WORKSPACE/" 2>&1 | tail -3 | tee -a "$LOG"
for f in build_wheat_scene_v18.py render_wheat_mrq_v18.py; do
    [ -f "$WORKSPACE/$f" ] || { log "FATAL: $f missing"; self_destroy "script_pull_fail"; }
done
touch "$WORKSPACE/stage2v18_done.flag"
log "STAGE 2 done"

# ============================================================
# STAGE 3: create Farmland.uproject (content-only — no C++ module)
# v18-first-attempt failed because STAGE 4 couldn't build the FarmlandEditor
# target (Sequencer plugin name was wrong) — then the editor SEGV'd because
# the game module .so was missing. Content-only sidesteps that entirely:
# no Modules, no Source/, no build step needed. UE5 runs the editor straight
# against the bundled UnrealEditor binary using only /Content/ assets.
# ============================================================
log "STAGE 3: creating content-only Farmland.uproject"
PROJECT_DIR="$WORKSPACE/Farmland"
UPROJECT="$PROJECT_DIR/Farmland.uproject"
mkdir -p "$PROJECT_DIR/Content" "$PROJECT_DIR/Config"

cat > "$UPROJECT" <<'JSON'
{
    "FileVersion": 3,
    "EngineAssociation": "",
    "Category": "",
    "Description": "Wheat-field demo for farmland deployment v18",
    "Plugins": [
        { "Name": "PythonScriptPlugin",        "Enabled": true },
        { "Name": "EditorScriptingUtilities",  "Enabled": true },
        { "Name": "Bridge",                    "Enabled": false },
        { "Name": "MediaIOFramework",          "Enabled": false },
        { "Name": "TwinmotionContent",         "Enabled": false },
        { "Name": "GameplayMediaEncoder",      "Enabled": false },
        { "Name": "AnimToTexture",             "Enabled": false },
        { "Name": "CLionSourceCodeAccess",     "Enabled": false },
        { "Name": "OpenXR",                    "Enabled": false }
    ]
}
JSON

# Diagnostic: list what plugins the prebuilt UE5 actually has.
log "  plugins present in prebuilt engine:"
find "$UE_DIR/Engine/Plugins" -name '*.uplugin' 2>/dev/null | \
    sed -E 's|.*/([^/]+)\.uplugin|  - \1|' | sort -u | head -40 | tee -a "$LOG"

# DDC config — keep all derived data on local disk (not /root)
DDC_DIR="$WORKSPACE/ue_ddc"
mkdir -p "$DDC_DIR"
cat > "$PROJECT_DIR/Config/DefaultEngine.ini" <<INI
[InstalledDerivedDataBackendGraph]
MinimumDaysToKeepFile=7
Root=(Type=KeyLength, Length=120, Inner=AsyncPut)
AsyncPut=(Type=AsyncPut, Inner=Hierarchy)
Hierarchy=(Type=Hierarchical, Inner=Local)
Local=(Type=FileSystem, ReadOnly=false, Clean=false, Flush=false, PurgeTransient=true, DeleteUnused=true, UnusedFileAge=17, Path=${DDC_DIR})

[DerivedDataBackendGraph]
MinimumDaysToKeepFile=7
Root=(Type=KeyLength, Length=120, Inner=AsyncPut)
AsyncPut=(Type=AsyncPut, Inner=Hierarchy)
Hierarchy=(Type=Hierarchical, Inner=Local)
Local=(Type=FileSystem, ReadOnly=false, Clean=false, Flush=false, PurgeTransient=true, DeleteUnused=true, UnusedFileAge=17, Path=${DDC_DIR})

[URL]
[/Script/EngineSettings.GameMapsSettings]
GameDefaultMap=/Game/Farmland/Maps/Wheat
EditorStartupMap=/Game/Farmland/Maps/Wheat

; --- Kill every modal dialog source that trips up -unattended runs ---
[SourceControl.SourceControlSettings]
Provider=None

[/Script/UnrealEd.EditorLoadingSavingSettings]
bAutoSaveEnabled=False
bPromptBeforeAutoSaving=False
bPromptSCCOnSave=False

[/Script/UnrealEd.UnrealEdOptions]
bPromptForSCCOnSave=False
INI

export UE_SharedDataCachePath="$DDC_DIR"
export UE_LocalDataCachePath="$DDC_DIR"

# Need a real user (UE refuses root). Reuse v16/v17 'ue' user.
id ue >/dev/null 2>&1 || useradd -m -s /bin/bash ue
chown -R ue:ue "$WORKSPACE" 2>/dev/null
sudo -iu ue xdg-user-dirs-update 2>&1 | tee -a "$LOG"

touch "$WORKSPACE/stage3v18_done.flag"
log "STAGE 3 done — uproject at $UPROJECT"
deadline_check

# ============================================================
# STAGE 4: verify UE editor binary is ready (no C++ build needed for
# content-only project)
# ============================================================
UE_EDITOR="$UE_DIR/Engine/Binaries/Linux/UnrealEditor"
if [ ! -x "$UE_EDITOR" ]; then
    log "FATAL: UnrealEditor not executable at $UE_EDITOR"
    ls -la "$UE_DIR/Engine/Binaries/Linux/" 2>&1 | head -20 | tee -a "$LOG"
    self_destroy "editor_missing"
fi
log "  UnrealEditor ready at $UE_EDITOR"
touch "$WORKSPACE/stage4v18_done.flag"
log "STAGE 4 done"
deadline_check

# ============================================================
# STAGE 5: run scene + sequence builder
# ============================================================
log "STAGE 5: running build_wheat_scene_v18.py in UE editor"
SCENE_LOG="$WORKSPACE/scene_build_v18.log"
chown ue:ue "$WORKSPACE/build_wheat_scene_v18.py" "$WORKSPACE/render_wheat_mrq_v18.py"

sudo -u ue env HOME=/home/ue USER=ue \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/nvidia_icd.json \
    NVIDIA_DRIVER_CAPABILITIES=all \
    NVIDIA_VISIBLE_DEVICES=all \
    UE_SharedDataCachePath="$DDC_DIR" \
    UE_LocalDataCachePath="$DDC_DIR" \
    timeout 2400 \
    "$UE_EDITOR" "$UPROJECT" \
    -ExecutePythonScript="$WORKSPACE/build_wheat_scene_v18.py" \
    -RenderOffScreen -vulkan \
    -unattended -nopause -nosplash -nosound -nullrhi=0 \
    -SCCProvider=None -DisableSourceControl \
    -ddc=InstalledDerivedDataBackendGraph \
    -log 2>&1 | tee "$SCENE_LOG" | tail -30

SCENE_RC=${PIPESTATUS[0]}
log "  scene-builder exit: $SCENE_RC"
if [ "$SCENE_RC" -ne 0 ] && [ "$SCENE_RC" -ne 10 ] && [ "$SCENE_RC" -ne 11 ]; then
    # 0 and 10 are OK (10 = some editor shutdown codes). 11 is our explicit fail.
    # Anything else (crash, timeout) we treat as soft-fail and check marker.
    log "  scene-builder returned $SCENE_RC — checking marker"
fi

MARKER="$WORKSPACE/scene_build_marker.txt"
if [ ! -f "$MARKER" ]; then
    log "FATAL: scene build marker missing — Python script did not finish clean"
    rclone copy "$SCENE_LOG" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 || true
    self_destroy "scene_build_fail"
fi
log "  scene marker: $(cat "$MARKER")"
touch "$WORKSPACE/stage5v18_done.flag"
log "STAGE 5 done"
deadline_check

# ============================================================
# STAGE 6: count frames (render happened INSIDE STAGE 5 — the separate-
# invocation renderer was unreliable because load_level SEGVs UE5.4)
# ============================================================
NFRAMES=$(ls /workspace/frames_v18/*.png 2>/dev/null | wc -l)
log "STAGE 6: frames in /workspace/frames_v18: $NFRAMES"

if [ "$NFRAMES" -lt 30 ]; then
    log "FATAL: too few frames ($NFRAMES) produced"
    # upload scene log so we can see where rendering died
    rclone copy "$SCENE_LOG" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 || true
    self_destroy "render_fail"
fi

touch "$WORKSPACE/stage6v18_done.flag"
log "STAGE 6 done ($NFRAMES frames)"
deadline_check

# ============================================================
# STAGE 7: ffmpeg stitch
# ============================================================
log "STAGE 7: stitching mp4"
# MRQ filename pattern is frame_0000.png (or frame_0001.png etc).
# Detect the actual pattern.
first=$(ls /workspace/frames_v18/*.png 2>/dev/null | head -1)
log "  first frame: $first"
pattern=$(ls /workspace/frames_v18/*.png 2>/dev/null | head -1 | sed -E 's/[0-9]+\.png$/%04d.png/')
log "  ffmpeg pattern: $pattern"

ffmpeg -y -framerate 30 -pattern_type glob -i '/workspace/frames_v18/*.png' \
    -c:v libx264 -preset veryfast -pix_fmt yuv420p \
    -movflags +faststart \
    "$WORKSPACE/farmland_demo_v18_wheat.mp4" 2>&1 | tail -10 | tee -a "$LOG"

if [ ! -f "$WORKSPACE/farmland_demo_v18_wheat.mp4" ] || [ $(stat -c%s "$WORKSPACE/farmland_demo_v18_wheat.mp4") -lt 10000 ]; then
    log "FATAL: mp4 stitch failed"
    self_destroy "stitch_fail"
fi

MSZ=$(du -h "$WORKSPACE/farmland_demo_v18_wheat.mp4" | cut -f1)
log "  wheat demo: $WORKSPACE/farmland_demo_v18_wheat.mp4 ($MSZ)"

touch "$WORKSPACE/stage7v18_done.flag"
log "STAGE 7 done"

# ============================================================
# STAGE 8: upload
# ============================================================
log "STAGE 8: uploading"
cp "$WORKSPACE/farmland_demo_v18_wheat.mp4" "$WORKSPACE/farmland_demo.mp4"
rclone copy "$WORKSPACE/farmland_demo_v18_wheat.mp4" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
rclone copy "$WORKSPACE/farmland_demo.mp4"            gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"

# Upload a sample frame too (so user sees something on gdrive immediately)
SAMPLE=$(ls /workspace/frames_v18/*.png 2>/dev/null | head -1)
if [ -n "$SAMPLE" ]; then
    cp "$SAMPLE" "$WORKSPACE/sample_frame_v18.png"
    rclone copy "$WORKSPACE/sample_frame_v18.png" gdrive:airsim_farmland_demo/ 2>&1 | tail -3 | tee -a "$LOG"
fi

# Logs for forensics
rclone copy "$SCENE_LOG"   gdrive:airsim_farmland_demo/ 2>&1 || true
rclone copy "$RENDER_LOG"  gdrive:airsim_farmland_demo/ 2>&1 || true

touch "$WORKSPACE/stage8v18_done.flag"
log "STAGE 8 done"

# ============================================================
# FINISH
# ============================================================
cat > "$WORKSPACE/v18_environment.txt" <<EOF
# v18 wheat-field — canonical
scene_builder=build_wheat_scene_v18.py
renderer=render_wheat_mrq_v18.py (MoviePipeline)
project=Farmland.uproject (Python + MRQ plugins, no AirSim)
engine=UE5 5.4 prebuilt (gdrive cache)
level=/Game/Farmland/Maps/Wheat
sequence=/Game/Farmland/Sequences/FlyOver
resolution=1280x720
duration=60s @ 30fps
frames_rendered=$NFRAMES
generated_at=$(date -u +%FT%TZ)
EOF
rclone copy "$WORKSPACE/v18_environment.txt" gdrive:airsim_farmland_fixed/ 2>&1 | tail -3 | tee -a "$LOG"

log "=== ALL V18 STAGES COMPLETE — wheat mp4 shipped ==="
self_destroy "all_done"
