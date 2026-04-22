# Farmland on Vast.ai — All-Linux Pipeline

Six scripts that build a real UE5 farmland + AirSim drone demo entirely on a
Vast.ai GPU instance. No Windows. No Mac. No Epic Games Launcher.

## One-time manual step (2 min, browser)

1. **Create an Epic account** at https://www.epicgames.com/id/register (free)
2. **Link Epic ↔ GitHub** at https://www.unrealengine.com/en-US/ue-on-github
3. **Accept the invite** that lands at https://github.com/EpicGames
4. **Create a GitHub PAT** (classic, `repo` scope) — https://github.com/settings/tokens

After that, `https://github.com/EpicGames/UnrealEngine.git` is clonable with your PAT.

## On the Vast.ai instance (one SSH session)

```bash
# SSH in, then on the instance:
cd /workspace
git clone <this-repo> airsim_farmland
cd airsim_farmland/vastai

export GH_USER=your-github-username
export GH_PAT=ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxx

bash 01_clone_and_build_ue5.sh        # 2-3 hrs  — clone + compile UE5
bash 02_download_assets.sh            # 5 min    — CC0 meshes + textures
bash 03_build_farmland_project.sh     # 10 min   — UE5 Python scene builder
bash 04_add_airsim_and_package.sh     # 30 min   — AirSim plugin + Linux pak
bash 05_deploy_and_record.sh          # 5 min    — fly drone + record demo
# overlay step runs inside 05, producing farmland_demo_annotated.mp4
```

Total: **~3-4 hours wall-clock**, one-shot.

## Pull the video back

```bash
scp -P <vast-ssh-port> \
    root@<vast-ip>:/workspace/demo_output/farmland_demo_annotated.mp4 ./
```

## What the scripts do

| # | Script | What it does |
|---|---|---|
| 01 | `clone_and_build_ue5.sh` | Installs build deps, clones `EpicGames/UnrealEngine` at branch 5.4, runs `Setup.sh`/`GenerateProjectFiles.sh`/`make` |
| 02 | `download_assets.sh` | Pulls CC0 foliage meshes + PBR materials + HDRIs from PolyHaven/Quaternius via public API |
| 03 | `build_farmland_project.sh` | Creates a blank UE5 C++ project, runs a headless Python script that imports assets, spawns a landscape, places ~10k crop instances in rows, configures sky/lighting |
| 04 | `add_airsim_and_package.sh` | Clones Cosys-AirSim, copies plugin into the project, regenerates/rebuilds, cooks + packages a Linux Shipping build |
| 05 | `deploy_and_record.sh` | Launches the packaged binary under Xvfb, flies a lawnmower survey via `airsim` Python API, records front + downward cameras to MP4 |
| 06 | `add_overlays.py` | Post-processes the recorded video adding detection boxes, confidence scores, spray-plan minimap, metrics HUD |

## Cost estimate

- Vast.ai RTX 4090 / A6000: ~$0.50-0.70/hr
- Full run: ~4 hrs first time (UE5 compile dominates), ~1 hr on reruns
- **Total first run: ~$2-3**

The UE5 build (~100 GB on disk) is cacheable — snapshot the Vast.ai instance after step 01 and you can iterate on 02-05 in minutes.

## What you get

`/workspace/demo_output/farmland_demo_annotated.mp4` — 1920×1080, ~2 min,
side-by-side front + downward camera, with:

- UE5 Nanite foliage — ~10k crop instances in rows
- Lumen global illumination, HDRI sky, morning lighting
- Drone survey flight at 25 m altitude
- Post-overlay: health detection boxes, spray-plan minimap, mission HUD

## If something fails

| Symptom | Likely cause | Fix |
|---|---|---|
| Clone 01 fails with 404 | Epic↔GitHub not linked | Re-check step 2 of manual setup |
| UE5 compile OOM | Vast.ai box < 32 GB RAM | Use `make -j4` instead of `-j$(nproc)` |
| 02 asset URLs 404 | PolyHaven slug changed | Script falls back to Quaternius pack |
| 03 Python errors | UE Python API moved between minor versions | Edit `build_scene.py`, run `UnrealEditor --help-python` |
| 04 packaging fails | Missing build dep | Check `Saved/Logs/Farmland.log` in project dir |
| 05 no frames | AirSim API port 41451 not listening | `ss -tuln \| grep 41451`, re-launch binary |

## Honest tradeoffs vs. Electric Dreams base

- Scene quality: ~10-15% behind ED at drone altitude, ~30% at ground level
- Time: 3-4 hrs vs 2 hrs manual + 1 hr automated
- Portability: runs on any Linux box with a GPU, no asset upload needed
