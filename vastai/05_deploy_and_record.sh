#!/usr/bin/env bash
# =============================================================================
# Option A+ Step 3/3: Launch farmland + record demo video
# =============================================================================
# Runs ON the Vast.ai instance after packaging completes.
# Launches the packaged farmland binary, takes off a drone, flies a
# survey pattern, records 2 min of front+downward camera footage.
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
BINARY="${WORKSPACE}/FarmlandPackaged/LinuxNoEditor/Farmland.sh"
SETTINGS_SRC="${WORKSPACE}/airsim_farmland_settings.json"
OUT="${WORKSPACE}/demo_output"
mkdir -p "${OUT}"

log() { echo -e "\033[0;32m[DEMO]\033[0m $*"; }

# ── 1. AirSim settings (reuse rl-nmpc config, add downward multispectral) ──
cat > "${SETTINGS_SRC}" <<'JSON'
{
  "SettingsVersion": 1.2,
  "SimMode": "Multirotor",
  "ClockSpeed": 1.0,
  "ViewMode": "FlyWithMe",
  "Vehicles": {
    "Drone0": {
      "VehicleType": "SimpleFlight",
      "X": 0, "Y": 0, "Z": -5,
      "Cameras": {
        "FrontRGB": {
          "CaptureSettings": [
            {"ImageType": 0, "Width": 1920, "Height": 1080, "FOV_Degrees": 90}
          ],
          "X": 0.25, "Y": 0, "Z": -0.1
        },
        "DownRGB": {
          "CaptureSettings": [
            {"ImageType": 0, "Width": 1920, "Height": 1080, "FOV_Degrees": 90}
          ],
          "X": 0, "Y": 0, "Z": -0.3,
          "Pitch": -90, "Roll": 0, "Yaw": 0
        },
        "DownIR": {
          "CaptureSettings": [
            {"ImageType": 7, "Width": 640, "Height": 480, "FOV_Degrees": 90}
          ],
          "X": 0, "Y": 0, "Z": -0.3,
          "Pitch": -90, "Roll": 0, "Yaw": 0
        }
      }
    }
  },
  "TimeOfDay": {
    "Enabled": true,
    "StartDateTime": "2026-04-14 10:00:00",
    "CelestialClockSpeed": 1.0
  }
}
JSON

mkdir -p "${HOME}/Documents/AirSim"
cp "${SETTINGS_SRC}" "${HOME}/Documents/AirSim/settings.json"

# ── 2. Launch binary headlessly ─────────────────────────────────────────────
log "Launching farmland binary (Xvfb + vglrun)"
if ! pgrep -f "Xvfb :99" >/dev/null; then
    Xvfb :99 -screen 0 1920x1080x24 +extension GLX +render -noreset &
    sleep 2
fi
export DISPLAY=:99

chmod +x "${BINARY}"
"${BINARY}" -RenderOffScreen -nosound -ResX=1920 -ResY=1080 \
    > "${OUT}/airsim.log" 2>&1 &
SIM_PID=$!

log "Waiting for AirSim API (port 41451)..."
for i in $(seq 1 120); do
    if ss -tuln | grep -q 41451; then break; fi
    sleep 1
done

# ── 3. Fly survey + record ──────────────────────────────────────────────────
log "Flying survey + recording 2 min"
python3 - <<'PY'
import airsim, cv2, numpy as np, time, os

out = "/workspace/demo_output"
os.makedirs(out, exist_ok=True)

c = airsim.MultirotorClient(); c.confirmConnection()
c.enableApiControl(True); c.armDisarm(True)
c.takeoffAsync().join()
c.moveToZAsync(-25, 4).join()   # 25 m AGL survey altitude

# Lawnmower survey: 4 passes of 60 m each, 10 m apart
legs = [(60,0),(60,10),(0,10),(0,20),(60,20),(60,30),(0,30)]

fourcc = cv2.VideoWriter_fourcc(*'mp4v')
front = cv2.VideoWriter(f"{out}/front_rgb.mp4", fourcc, 15, (1920,1080))
down  = cv2.VideoWriter(f"{out}/down_rgb.mp4",  fourcc, 15, (1920,1080))

def grab():
    rs = c.simGetImages([
        airsim.ImageRequest("FrontRGB", airsim.ImageType.Scene, False, False),
        airsim.ImageRequest("DownRGB",  airsim.ImageType.Scene, False, False),
    ])
    for r, w in zip(rs, (front, down)):
        if r.height == 0: continue
        img = np.frombuffer(r.image_data_uint8, np.uint8).reshape(r.height, r.width, 3)
        w.write(img)

start = time.time()
for x, y in legs:
    c.moveToPositionAsync(x, y, -25, 3).join()
    for _ in range(20):
        grab(); time.sleep(0.066)
    if time.time() - start > 120: break

c.landAsync().join(); c.armDisarm(False); c.enableApiControl(False)
front.release(); down.release()
print("recording done")
PY

# ── 4. Merge the two camera feeds side-by-side ─────────────────────────────
log "Merging front+down feeds"
ffmpeg -y -i "${OUT}/front_rgb.mp4" -i "${OUT}/down_rgb.mp4" \
    -filter_complex "[0:v]scale=960:540[l];[1:v]scale=960:540[r];[l][r]hstack" \
    -c:v libx264 -pix_fmt yuv420p -crf 20 \
    "${OUT}/farmland_demo.mp4" 2>&1 | tail -5

kill "${SIM_PID}" 2>/dev/null || true

log "Adding disease/spray overlays"
python3 "$(dirname "$0")/06_add_overlays.py" \
    --input "${OUT}/farmland_demo.mp4" \
    --output "${OUT}/farmland_demo_annotated.mp4"

log "Done."
log "  Raw:       ${OUT}/farmland_demo.mp4"
log "  Annotated: ${OUT}/farmland_demo_annotated.mp4"
log ""
log "Download from your local machine:"
log "  scp -P <ssh-port> root@<vast-ip>:${OUT}/farmland_demo_annotated.mp4 ./"
