# autonomous_chain_v7.sh — what changed vs v6

## Why v7 exists

v6 ran end-to-end and produced a real 60 s / 720p / 30 fps GPU-rendered mp4
(`farmland_demo_v6b.mp4`, 794 KB) on vastai instance 35374458 on 2026-04-21.
The pipeline works. But the video shows UE5's stock **OpenWorld template**
(empty checkerboard plane + sky + snow hills) instead of the farmland.

## Root cause

`airsim_farmland/vastai/03_build_farmland_project.sh` creates the farmland
level at `/Game/Maps/Main` (line 116) but the `DefaultEngine.ini` it writes
(lines 256–270) contains ONLY the DDC (derived data cache) config. It never
adds the `[/Script/EngineSettings.GameMapsSettings]` section. Without
`GameDefaultMap=/Game/Maps/Main`, a `UnrealEditor -game` launch with no
map arg falls back to `/Engine/Maps/Templates/OpenWorld`.

The comment on line 244 — "Also write to DefaultEngine.ini so the packaged
build opens this map" — admits intent, but the implementation below it
only contains the DDC block.

## v7 fixes (belt + braces)

1. **STAGE 2.5 NEW — INI patch.** After extraction, v7 appends (or rewrites)
   `[/Script/EngineSettings.GameMapsSettings]` in
   `/workspace/Farmland/Config/DefaultEngine.ini` with `GameDefaultMap`,
   `EditorStartupMap`, `ServerDefaultMap`, `TransitionMap` all pointing at
   `/Game/Maps/Main`. Preserves the existing DDC config block.
2. **Explicit map CLI arg on every launch.** STAGE 3 (nullrhi) and STAGE 4
   strategies A/B/C all pass `$FARMLAND_MAP` as the positional arg right
   after the `.uproject` path — `UnrealEditor <uproject> <map> -game ...`.
3. **Hardened boot detection.** New `verify_correct_map()` helper refuses
   any log that shows `/Engine/Maps/Templates/OpenWorld` — if strategy A
   silently loads the template, v7 falls through to B instead of accepting
   it. v6 treated any `LogWorld: Bringing World` as success.
4. All v6 fixes preserved: `chown -R ue:ue /workspace`, NVIDIA Vulkan ICD
   copy, mesa ICD purge, clear stale DDC.

## v6 fixes that stay (don't remove)

- chown /workspace to user `ue` before launching UE (DDC SIGSEGV in v5)
- Copy `/etc/vulkan/icd.d/nvidia_icd.json` → `/usr/share/vulkan/icd.d/`
- Purge mesa ICDs from `/usr/share/vulkan/icd.d/`
- Clear stale DDC so it rebuilds for this GPU
- 3 × 15 min render strategies with 900 s UE-launch timeout
- Self-destroy on success, failure, or 3 hr deadline

## Artifact naming (v7)

Script writes:
- `autonomous_v7.log` (heartbeat, 5 min cadence to `gdrive:airsim_farmland_logs/`)
- `nullrhi_boot.log` → uploaded to gdrive as `nullrhi_boot_v7.log`
- `b1_launch_v7a.log`, `b1_launch_v7b.log`, `b1_launch_v7c.log`
- `farmland_demo_v7a.mp4` OR `farmland_demo_v7b.mp4` OR `farmland_demo_v7c.mp4`
- A canonical copy as `farmland_demo.mp4`

## How to run on a fresh vastai box

Same as v6:
```bash
# From outside (laptop):
export GH_USER=abdul-mannan-khan
export GH_PAT=ghp_...   # see memory/github_pat.md
bash airsim_farmland/vastai/tunnel/resume.sh   # picks a 4090, opens tunnel

# From inside the vastai instance:
rclone copy gdrive:airsim_farmland_scripts/autonomous_chain_v7.sh /workspace/
chmod +x /workspace/autonomous_chain_v7.sh
INSTANCE_ID=<instance_id> nohup /workspace/autonomous_chain_v7.sh \
    > /workspace/v7_out.log 2>&1 &
```

## What v7 proves if the mp4 shows real farmland

- INI-level map resolution works on this UE5 build.
- The farmland scene (meshes, lights, drone via AirSim plugin) renders on
  a headless 4090 via Vulkan.
- The 03_build_farmland_project.sh bug is cosmetic once we patch at deploy
  time; a permanent fix would be to add the `[GameMapsSettings]` block to
  the `DefaultEngine.ini` template in that script.

## If v7 STILL shows OpenWorld template

Possibilities to investigate:
- `/Game/Maps/Main.umap` may not exist in the tarball (STAGE 2.5 logs this).
- The level may have been created with `EditorLevelLibrary.new_level()` but
  not saved persistently — check `03_build_farmland_project.sh:241`
  `ell.save_current_level()`.
- There may be a `DefaultGame.ini` `[GameMapsSettings]` overriding ours.
- Run a v8 that inspects `Farmland/Content/Maps/` contents before launch
  and dumps all `.ini` with `[GameMapsSettings]` sections.
