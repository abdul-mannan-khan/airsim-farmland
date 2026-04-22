#!/usr/bin/env bash
# =============================================================================
# Step 4/5: Add Cosys-AirSim plugin + package Linux Shipping binary
# =============================================================================
set -euo pipefail

: "${WORKSPACE:=/workspace}"
UE_DIR="${WORKSPACE}/UnrealEngine"
PROJECT_DIR="${WORKSPACE}/Farmland"
UPROJECT="${PROJECT_DIR}/Farmland.uproject"
AIRSIM_DIR="${WORKSPACE}/Cosys-AirSim"
OUT="${WORKSPACE}/FarmlandPackaged"

log() { echo -e "\033[0;32m[PKG]\033[0m $*"; }

# ── 1. Clone + build Cosys-AirSim ───────────────────────────────────────────
log "1/4  Cloning + building Cosys-AirSim"
if [ ! -d "${AIRSIM_DIR}" ]; then
    git clone --depth 1 https://github.com/Cosys-Lab/Cosys-AirSim.git "${AIRSIM_DIR}"
fi
cd "${AIRSIM_DIR}"
# Skip setup/build if rpclib + AirLib already built (done earlier in a parallel session)
if [ -d "${AIRSIM_DIR}/AirLib/lib" ] || [ -d "${AIRSIM_DIR}/cmake/rpclib_wrapper/build" ]; then
    log "  AirLib already built — skipping setup.sh/build.sh"
else
    export DEBIAN_FRONTEND=noninteractive
    sudo add-apt-repository -y ppa:ubuntu-toolchain-r/test < /dev/null >/dev/null 2>&1 || true
    bash ./setup.sh < /dev/null
    bash ./build.sh < /dev/null
fi

# ── 2. Copy plugin into the Farmland project ──────────────────────────────
log "2/4  Installing AirSim plugin into Farmland project"
mkdir -p "${PROJECT_DIR}/Plugins"
rm -rf "${PROJECT_DIR}/Plugins/AirSim"
cp -r "${AIRSIM_DIR}/Unreal/Plugins/AirSim" "${PROJECT_DIR}/Plugins/AirSim"

# Enable the plugin in the uproject
python3 - <<PY
import json, pathlib
p = pathlib.Path("${UPROJECT}")
d = json.loads(p.read_text())
plugins = d.setdefault("Plugins", [])
names = {x["Name"] for x in plugins}
for name in ("AirSim",):
    if name not in names:
        plugins.append({"Name": name, "Enabled": True})
p.write_text(json.dumps(d, indent=2))
PY

# AirSim also needs these engine modules referenced in the build
cat > "${PROJECT_DIR}/Source/Farmland/Farmland.Build.cs" <<'CS'
using UnrealBuildTool;
public class Farmland : ModuleRules {
    public Farmland(ReadOnlyTargetRules Target) : base(Target) {
        PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
        PublicDependencyModuleNames.AddRange(new string[]
            { "Core", "CoreUObject", "Engine", "InputCore",
              "PhysicsCore", "AIModule", "NavigationSystem",
              "UMG", "SlateCore", "Slate", "RenderCore" });
    }
}
CS

# ── 3. Regenerate + compile game module with AirSim ────────────────────────
log "3/4  Regenerating project files + compiling with AirSim"
"${UE_DIR}/Engine/Build/BatchFiles/Linux/GenerateProjectFiles.sh" \
    -project="${UPROJECT}" -game -rocket
"${UE_DIR}/Engine/Build/BatchFiles/Linux/Build.sh" \
    FarmlandEditor Linux Development "${UPROJECT}" -waitmutex
"${UE_DIR}/Engine/Build/BatchFiles/Linux/Build.sh" \
    Farmland Linux Shipping "${UPROJECT}" -waitmutex

# ── 4. Cook + package Linux Shipping build ──────────────────────────────────
log "4/4  Packaging Linux Shipping binary (15-30 min)"
mkdir -p "${OUT}"

# DDC override (same as step 03 — UE source builds need explicit writable cache)
DDC_DIR="${WORKSPACE}/ue_ddc"
mkdir -p "${DDC_DIR}"
export UE_SharedDataCachePath="${DDC_DIR}"
export UE_LocalDataCachePath="${DDC_DIR}"

"${UE_DIR}/Engine/Build/BatchFiles/RunUAT.sh" BuildCookRun \
    -project="${UPROJECT}" \
    -noP4 -platform=Linux -clientconfig=Shipping \
    -cook -allmaps -build -stage -pak -archive \
    -archivedirectory="${OUT}" \
    -ddc=InstalledDerivedDataBackendGraph \
    -utf8output

log "Package complete."
log "  Binary: ${OUT}/LinuxNoEditor/Farmland.sh"
log ""
log "Next: bash 05_deploy_and_record.sh"
