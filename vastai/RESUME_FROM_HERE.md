# Resume from where we got to (2026-04-15 checkpoint)

This document lets a fresh session pick up the AirSim Farmland deployment
without re-discovering the 10+ patches and perm fixes.

## What's in the Drive backup

`gdrive:airsim_farmland_backup_2026-04-15/`

| File | Contents |
|---|---|
| `farmland_pipeline_v2_backup.tar.gz` | All six pipeline scripts (01..07) + chain_v2b + tunnel setup |
| `airsim_patched_source_v2.tar.gz` | Cosys-AirSim plugin `Source/` with all UE5 fixes applied |
| `farmland_project_source.tar.gz` | UE5 project skeleton (uproject + Source + Config) |
| `farmland_step03_output.tar.gz` | Scene builder output (currently empty — known limitation) |

## The 10+ fixes already applied (don't re-discover these)

1. **eduroam port block** → use cloudflared tunnel + ntfy.sh (see `vastai/tunnel/`)
2. **UE5 refuses root** → create `ueuser` (uid 2000) + chown /workspace
3. **`sudo -H` ignored** → use `env HOME=/home/ueuser …` explicitly in chain runner
4. **UE5 DDC unwritable** → project's `Config/DefaultEngine.ini` points DDC at `/workspace/ue_ddc`; also set `UE_LocalDataCachePath` env var
5. **Bridge / PCG / Landmass plugins fail** → mark Enabled=false in uproject
6. **`apt-get install`, `add-apt-repository` interactive prompt** → pre-add PPA with `-y`, run setup.sh with `< /dev/null`
7. **`yes '' | setup.sh` SIGPIPE** → don't use `yes`, use `< /dev/null`
8. **Stale `Runtime/Engine/Public/` includes in AirSim** → `sed -i 's|Runtime/Engine/Public/||g'` all Source files
9. **`#include "../Private/ScenePrivate.h"`** (reaches into Renderer private, breaks UE5) → delete that line in `Annotation/ObjectAnnotator.cpp`
10. **`FPrimitiveSceneInfo` incomplete type** after removing ScenePrivate.h → stub `SceneProxy->GetPrimitiveSceneInfo()->GetPersistentIndex().Index` with `-1`
11. **`/workspace/FarmlandPackaged` permission denied** → `mkdir` + chown to ueuser BEFORE step 04 runs
12. **NuGet lock file owned by root** → `rm -rf /tmp/NuGetScratch` + recreate 1777
13. **`.debug` AND `.sym` manifest files missing** (from aggressive disk cleanup) → for every `.so` in `Engine/Binaries/Linux/`, `touch` a matching `.debug` AND `.sym` placeholder. Do BOTH — UBT checks both extensions.
14. **Lesson**: do NOT delete `.debug` / `.sym` from UE5 Binaries — UBT manifest rebuild expects them.

## To resume on a fresh Vast.ai instance

```bash
# 1. Launch instance + tunnel (same recipe as before)
export GH_USER=abdul-mannan-khan
export GH_PAT=<fresh PAT with repo + write:packages>
bash /home/it-services/ros2_ws/src/airsim_farmland/vastai/tunnel/resume.sh

# 2. On the instance, SSH in via port 2222 and run step 01 (UE5 build)
bash /workspace/vastai/01_clone_and_build_ue5.sh   # ~2-3 hr

# 3. Apply ALL known fixes up front (pre-empt the debug cycles)
rclone copy gdrive:airsim_farmland_backup_2026-04-15/ /workspace/
tar xzf /workspace/farmland_pipeline_v2_backup.tar.gz -C /workspace/
# (scripts already include the fixes)

# 4. Create ueuser + perms
useradd -m -s /bin/bash -u 2000 ueuser
echo "ueuser ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/ueuser
mkdir -p /workspace/Farmland /workspace/FarmlandPackaged /workspace/demo_output /workspace/ue_ddc /home/ueuser/Documents /home/ueuser/.config /home/ueuser/.nuget
chown -R ueuser:ueuser /workspace/UnrealEngine /workspace/Farmland /workspace/FarmlandPackaged /workspace/demo_output /workspace/ue_ddc /home/ueuser

# 5. Drop the pre-patched AirSim source in place
tar xzf /workspace/airsim_patched_source_v2.tar.gz -C /tmp/
git clone --depth 1 https://github.com/Cosys-Lab/Cosys-AirSim.git /workspace/Cosys-AirSim
rm -rf /workspace/Cosys-AirSim/Unreal/Plugins/AirSim/Source
mv /tmp/Source /workspace/Cosys-AirSim/Unreal/Plugins/AirSim/Source
chown -R ueuser:ueuser /workspace/Cosys-AirSim

# 6. Run chain_v2b which handles steps 03 → 04 → 05 → 07
tmux new-session -d -s chain "GH_USER=$GH_USER GH_PAT=$GH_PAT bash /workspace/chain_v2b.sh 2>&1 | tee /workspace/chain.log"
```

## Docker container publishing

Step 07 pushes to `ghcr.io/abdul-mannan-khan/airsim-farmland:latest`. To use later:

```bash
docker pull ghcr.io/abdul-mannan-khan/airsim-farmland:latest
docker run --gpus all --rm -v $PWD/output:/opt/farmland-config/output \
    ghcr.io/abdul-mannan-khan/airsim-farmland:latest
```

## Known limitations

- **Scene builder** (step 03) still saves to transient level (fix is in this repo's
  latest `03_build_farmland_project.sh` — creates `/Game/Maps/Main` persistent level).
  First-run demo will use UE5's default empty map. A second run with the patched
  script will produce actual farmland.
- **Assets** from PolyHaven/Quaternius slugs all 404'd. Step 03 falls back to
  engine built-in `Cylinder` / `Cone` meshes as crop proxies.
