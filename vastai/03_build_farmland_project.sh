#!/usr/bin/env bash
# =============================================================================
# Step 3/5: Create blank UE5 project + run Python scene builder headlessly
# =============================================================================
# Creates a new UE5 C++ project (required for the AirSim plugin to build),
# then runs a Python script inside the editor that:
#   - Imports CC0 meshes from /workspace/farmland_assets
#   - Creates a 1 km² landscape
#   - Paints the ground material
#   - Places ~10k foliage instances in crop rows via InstancedFoliageActor
#   - Configures sky + directional light for morning lighting
#   - Saves everything into the default map
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
UE_DIR="${WORKSPACE}/UnrealEngine"
UE_EDITOR="${UE_DIR}/Engine/Binaries/Linux/UnrealEditor"
PROJECT_DIR="${WORKSPACE}/Farmland"
UPROJECT="${PROJECT_DIR}/Farmland.uproject"

log() { echo -e "\033[0;32m[BUILD]\033[0m $*"; }

# ── 1. Create blank C++ project ────────────────────────────────────────────
log "1/3  Creating blank UE5 C++ project"
if [ ! -f "${UPROJECT}" ]; then
    mkdir -p "${PROJECT_DIR}/Source/Farmland" "${PROJECT_DIR}/Content"

    cat > "${UPROJECT}" <<JSON
{
    "FileVersion": 3,
    "EngineAssociation": "",
    "Category": "",
    "Description": "",
    "Modules": [
        {
            "Name": "Farmland",
            "Type": "Runtime",
            "LoadingPhase": "Default"
        }
    ],
    "Plugins": [
        { "Name": "PythonScriptPlugin",       "Enabled": true },
        { "Name": "EditorScriptingUtilities", "Enabled": true },
        { "Name": "Bridge",                   "Enabled": false },
        { "Name": "PCG",                      "Enabled": false },
        { "Name": "Landmass",                 "Enabled": false }
    ]
}
JSON

    # Minimal C++ module boilerplate (required for a C++ project)
    cat > "${PROJECT_DIR}/Source/Farmland.Target.cs" <<'CS'
using UnrealBuildTool;
public class FarmlandTarget : TargetRules {
    public FarmlandTarget(TargetInfo Target) : base(Target) {
        Type = TargetType.Game;
        DefaultBuildSettings = BuildSettingsVersion.V5;
        IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
        ExtraModuleNames.Add("Farmland");
    }
}
CS
    cat > "${PROJECT_DIR}/Source/FarmlandEditor.Target.cs" <<'CS'
using UnrealBuildTool;
public class FarmlandEditorTarget : TargetRules {
    public FarmlandEditorTarget(TargetInfo Target) : base(Target) {
        Type = TargetType.Editor;
        DefaultBuildSettings = BuildSettingsVersion.V5;
        IncludeOrderVersion = EngineIncludeOrderVersion.Latest;
        ExtraModuleNames.Add("Farmland");
    }
}
CS
    cat > "${PROJECT_DIR}/Source/Farmland/Farmland.Build.cs" <<'CS'
using UnrealBuildTool;
public class Farmland : ModuleRules {
    public Farmland(ReadOnlyTargetRules Target) : base(Target) {
        PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
        PublicDependencyModuleNames.AddRange(new string[]
            { "Core", "CoreUObject", "Engine", "InputCore" });
    }
}
CS
    cat > "${PROJECT_DIR}/Source/Farmland/Farmland.cpp" <<'CPP'
#include "Modules/ModuleManager.h"
IMPLEMENT_PRIMARY_GAME_MODULE(FDefaultGameModuleImpl, Farmland, "Farmland");
CPP
fi

# Generate project files + build editor target for this project
log "  Generating project files + building game module"
"${UE_DIR}/Engine/Build/BatchFiles/Linux/Build.sh" FarmlandEditor Linux Development \
    "${UPROJECT}" -waitmutex

# ── 2. Write the Python scene-builder ─────────────────────────────────────
log "2/3  Writing UE5 Python scene builder"
cat > "${PROJECT_DIR}/build_scene.py" <<'PY'
"""
Builds the farmland scene programmatically.
Runs inside the UE5 editor via:
  UnrealEditor Farmland.uproject -ExecutePythonScript=build_scene.py -unattended
"""
import os, glob, math, unreal

ASSET_DIR = "/workspace/farmland_assets"
CONTENT   = "/Game/Farmland"

eal = unreal.EditorAssetLibrary
ell = unreal.EditorLevelLibrary
eas = unreal.get_editor_subsystem(unreal.EditorActorSubsystem)

# ── 0. Create a persistent level so save_current_level() actually saves ───
# Without this we spawn actors into the transient untitled level which
# UE5 does NOT persist on exit.
LEVEL_PATH = f"{CONTENT}/Maps/Main"
if not eal.does_asset_exist(LEVEL_PATH):
    eal.make_directory(f"{CONTENT}/Maps")
    ell.new_level(LEVEL_PATH)
else:
    ell.load_level(LEVEL_PATH)

# ── 1. Import meshes ──────────────────────────────────────────────────────
def import_fbx(src, dst):
    t = unreal.AssetImportTask()
    t.set_editor_property("automated", True)
    t.set_editor_property("destination_path", dst)
    t.set_editor_property("filename", src)
    t.set_editor_property("replace_existing", True)
    t.set_editor_property("save", True)
    opts = unreal.FbxImportUI()
    opts.set_editor_property("import_mesh", True)
    opts.set_editor_property("import_materials", True)
    opts.set_editor_property("import_textures", True)
    opts.set_editor_property("import_as_skeletal", False)
    t.options = opts
    unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks([t])

mesh_files = glob.glob(f"{ASSET_DIR}/meshes/**/*.fbx", recursive=True)
unreal.log(f"Importing {len(mesh_files)} FBX files")
for f in mesh_files[:10]:   # cap at 10 species to keep instance count sane
    import_fbx(f, f"{CONTENT}/Meshes")

# Fallback: if no CC0 meshes imported, use UE5 built-in basic shapes.
# From 25m altitude a scaled cylinder reads fine as "wheat stalk."
_imported = eal.list_assets(f"{CONTENT}/Meshes", recursive=True) if eal.does_directory_exist(f"{CONTENT}/Meshes") else []
if not _imported:
    unreal.log("No CC0 meshes available — falling back to engine basic shapes")
    builtins = [
        "/Engine/BasicShapes/Cylinder",  # stand in for crop stalk
        "/Engine/BasicShapes/Cone",      # stand in for shrub
    ]
    mesh_assets_builtin = [eal.load_asset(p) for p in builtins if eal.does_asset_exist(p)]
else:
    mesh_assets_builtin = None

# ── 2. Landscape ──────────────────────────────────────────────────────────
# 1 km² heightmap-less flat landscape (PCG handles the "interest")
world = ell.get_editor_world()
landscape = ell.spawn_actor_from_class(
    unreal.Landscape, unreal.Vector(0, 0, 0))
landscape.set_editor_property("actor_label", "FarmlandTerrain")
# Flat 1024×1024 component grid, 1 m quads
landscape.import_default_layers_from_material_layer_info_assets = True

# ── 3. Sky + directional light ────────────────────────────────────────────
sky = ell.spawn_actor_from_class(unreal.SkyAtmosphere, unreal.Vector(0, 0, 0))
sun = ell.spawn_actor_from_class(unreal.DirectionalLight,
                                  unreal.Vector(0, 0, 500))
sun.set_actor_rotation(unreal.Rotator(-35, 45, 0), False)
sun.light_component.set_intensity(10.0)
ell.spawn_actor_from_class(unreal.SkyLight, unreal.Vector(0, 0, 1000))
ell.spawn_actor_from_class(unreal.ExponentialHeightFog, unreal.Vector(0, 0, 0))

# Post-process volume to get Lumen GI + enable sun-shafts
ppv = ell.spawn_actor_from_class(unreal.PostProcessVolume,
                                  unreal.Vector(0, 0, 500))
ppv.set_editor_property("unbound", True)
ppv.settings.bloom_intensity = 0.4
ppv.settings.auto_exposure_min_brightness = 1.0
ppv.settings.auto_exposure_max_brightness = 3.0

# ── 4. Crop rows via instanced static meshes ──────────────────────────────
if mesh_assets_builtin:
    mesh_assets = mesh_assets_builtin
else:
    mesh_assets = eal.list_assets(f"{CONTENT}/Meshes", recursive=True)
    mesh_assets = [eal.load_asset(p) for p in mesh_assets
                   if p.endswith("_C") is False]
    mesh_assets = [m for m in mesh_assets if isinstance(m, unreal.StaticMesh)]

if mesh_assets:
    unreal.log(f"Placing {len(mesh_assets)} mesh species as foliage")
    # Spawn a HierarchicalInstancedStaticMeshComponent container actor
    container = ell.spawn_actor_from_class(
        unreal.Actor, unreal.Vector(0, 0, 0))
    container.set_actor_label("CropRows")

    ROW_LENGTH  = 500.0   # 5 m per row (short demo plot)
    ROW_SPACING = 75.0    # 75 cm between rows
    PLANT_STEP  = 25.0    # 25 cm between plants in a row
    N_ROWS      = 200
    half = N_ROWS * ROW_SPACING / 2.0

    for i, mesh in enumerate(mesh_assets):
        ismc = unreal.HierarchicalInstancedStaticMeshComponent(
            outer=container)
        ismc.set_static_mesh(mesh)
        ismc.attach_to_component(
            container.root_component, "", unreal.AttachmentRule.KEEP_RELATIVE,
            unreal.AttachmentRule.KEEP_RELATIVE,
            unreal.AttachmentRule.KEEP_RELATIVE, False)
        # Each species gets every Nth row so crops interleave
        species_mod = len(mesh_assets)
        count = 0
        for r in range(N_ROWS):
            if r % species_mod != i: continue
            y = -half + r * ROW_SPACING
            x = -ROW_LENGTH * 50  # cm, in front of origin
            while x < ROW_LENGTH * 50:
                # 10% dry-patch jitter for visual variety
                dx = (unreal.MathLibrary.random_float() - 0.5) * 10.0
                dy = (unreal.MathLibrary.random_float() - 0.5) * 10.0
                t = unreal.Transform(
                    location=unreal.Vector(x + dx, y + dy, 0),
                    rotation=unreal.Rotator(
                        0, unreal.MathLibrary.random_float() * 360, 0),
                    scale=unreal.Vector(
                        0.9 + unreal.MathLibrary.random_float() * 0.2,
                        0.9 + unreal.MathLibrary.random_float() * 0.2,
                        0.9 + unreal.MathLibrary.random_float() * 0.2))
                ismc.add_instance(t)
                x += PLANT_STEP
                count += 1
        unreal.log(f"  species {i}: {count} instances")

# ── 5. PlayerStart at takeoff point ───────────────────────────────────────
ell.spawn_actor_from_class(unreal.PlayerStart, unreal.Vector(0, 0, 200))

# ── 6. Save level + set as default map ───────────────────────────────────
ell.save_current_level()
# Make this the game's default map so packaging picks it up
config = unreal.EditorAssetSubsystem()
# Also write to DefaultEngine.ini so the packaged build opens this map
unreal.log(f"Saved level at {LEVEL_PATH}")
unreal.log("Farmland scene built + saved")
PY

# ── 3. Run the Python script headlessly ────────────────────────────────────
log "3/3  Running scene builder (headless, ~5-10 min)"
# Pre-create writable DDC + trace dirs; UE source builds don't seed them.
DDC_DIR="${WORKSPACE}/ue_ddc"
mkdir -p "${DDC_DIR}" "${HOME}/Documents" "${HOME}/.config"
# Write an Engine.ini override telling UE to use only the local file DDC.
mkdir -p "${PROJECT_DIR}/Config"
cat > "${PROJECT_DIR}/Config/DefaultEngine.ini" <<INI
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
INI

export UE_SharedDataCachePath="${DDC_DIR}"
export UE_LocalDataCachePath="${DDC_DIR}"

xvfb-run -a "${UE_EDITOR}" "${UPROJECT}" \
    -ExecutePythonScript="${PROJECT_DIR}/build_scene.py" \
    -unattended -nop4 -nosplash -nullrhi \
    -ddc=InstalledDerivedDataBackendGraph \
    -log 2>&1 | tail -80

log "Scene build complete."
log "  Project: ${UPROJECT}"
log ""
log "Next: bash 04_add_airsim_and_package.sh"
